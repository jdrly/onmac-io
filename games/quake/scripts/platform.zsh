# Quakes on Mac: the one place for the folders, the engine's components and the games. Sourced,
# not run. docs/platform.md has the design; this file is what the scripts and every app's backend
# read it from.
#
# Where things are, three ways:
#   QOM_ROOT=/abs/dir   a sandbox: support/, downloads/ and logs/ under that folder, and the
#                       folders of an older install (old/) too. Nothing outside it is read or
#                       written: scripts/test-platform.zsh runs the whole backend that way.
#   QOM_SHARED=1        the shared folder every app uses (the backend sets this):
#                         ~/Library/Application Support/Quakes on Mac/
#                           layout              this layout's number
#                           engine/             the Wine engine and the components
#                           bottle/             the one Wine prefix: Steam, Quake Live, Quake 4
#                           games/quake/        the native Quake's data and home
#                           games/quake2/       the native Quake II's data and home
#                           settings/           shared.conf and one file per game
#                           backups/  run/  .lock
#                         ~/Library/Caches/Quakes on Mac/downloads/
#                         ~/Library/Logs/Quakes on Mac/
#   neither             a development checkout: work/ (or QL_WORK), as every script here. The
#                       folders inside are the same, so the two layouts are one.
QOM_NAME="Quakes on Mac"
QOM_LAYOUT=1
if [[ -n "${QOM_ROOT:-}" ]]; then
  [[ "$QOM_ROOT" == /* ]] || { print -r -- "@error QOM_ROOT must be an absolute path"; exit 1; }
  export QL_WORK="$QOM_ROOT/support" QL_DOWNLOADS="$QOM_ROOT/downloads" QL_LOGS="$QOM_ROOT/logs"
  QOM_OLD_QL="$QOM_ROOT/old/QL on Mac"
  QOM_OLD_QL_CACHE="$QOM_ROOT/old/cache"
elif [[ "${QOM_SHARED:-0}" == 1 ]]; then
  export QL_WORK="$HOME/Library/Application Support/$QOM_NAME"
  export QL_DOWNLOADS="$HOME/Library/Caches/$QOM_NAME/downloads" QL_LOGS="$HOME/Library/Logs/$QOM_NAME"
  # QL on Mac 0.1.0's folders: read by status, moved from only by the move command
  QOM_OLD_QL="$HOME/Library/Application Support/QL on Mac"
  QOM_OLD_QL_CACHE="$HOME/Library/Caches/QL on Mac/downloads"
else
  QOM_OLD_QL="" QOM_OLD_QL_CACHE=""
fi
unset QL_ENGINE   # one engine: nothing here runs on a copy of it
source "${${(%):-%x}:A:h}/common.zsh"

GAMES_DIR="$WORK/games"
SETTINGS_DIR="$WORK/settings"
BACKUPS="$WORK/backups"
RUN="$WORK/run"
LOCK="$WORK/.lock"
PE32_DIR="$ENGINE/lib/wine/i386-windows"

# --- the games --------------------------------------------------------------------------------
# kind: wine (a Windows program in the bottle, started through Steam) or native (a Mac program
# in an app bundle, its data in games/<game>). For a native game the Steam app is where an
# owner's data can be copied from.
QOM_GAMES=(quake quake2 quake4 quakelive)
typeset -A G_TITLE G_KIND G_APPID G_EXE G_STEAMDIR G_BUNDLE
G_TITLE=(quake "Quake" quake2 "Quake II" quake4 "Quake 4" quakelive "Quake Live")
G_KIND=(quake native quake2 native quake4 wine quakelive wine)
G_APPID=(quake 2310 quake2 2320 quake4 2210 quakelive 282440)
G_EXE=(quake4 Quake4.exe quakelive quakelive_steam.exe)
G_STEAMDIR=(quake "Quake" quake2 "Quake 2" quake4 "Quake 4" quakelive "Quake Live")   # under steamapps/common
G_BUNDLE=(quake ezQuake.app quake2 Q2PRO.app)
is_game() { (( ${QOM_GAMES[(I)$1]} )); }
game_dir() { # where a game's files are: Steam's folder in the bottle, or games/<game>
  [[ "${G_KIND[$1]}" == wine ]] && print -r -- "$STEAM_DIR/steamapps/common/${G_STEAMDIR[$1]}" || print -r -- "$GAMES_DIR/$1"
}
steam_copy_dir() { print -r -- "$STEAM_DIR/steamapps/common/${G_STEAMDIR[$1]}"; }
# glmt's log of a Wine game: GLMT_LOG has %p, the program's name in lower case without .exe
game_glmt_log() { print -r -- "$LOGS/glmt-${${G_EXE[$1]:l}%.exe}.log"; }

# --- the components ---------------------------------------------------------------------------
# The files this project puts into the engine, built once for every game (scripts/engine.zsh)
# from patches/wine, patches/wine-q4 and glmt/. A folder of components has the six files, SERIAL
# and STAMP. The serial number is bumped with every change that ships: an app puts its
# components into the engine only if its number is higher than the engine's, so the oldest app
# on a Mac cannot take the engine back (docs/platform.md, "Components and versions").
QOM_COMPONENTS_SERIAL=3
COMPONENT_UNIX=(winemac.so win32u.so libglmt.dylib opengl32.so winecoreaudio.so)
COMPONENT_PE32=(opengl32.dll)
# what each file must hold to be the one for every game (a half-patched set is refused):
#   winemac.so        glmt's glue, the Space, the built-in list with both games, the raw mouse
#   opengl32.so       batching, the same list, id Tech 4's table
#   winecoreaudio.so  the switch that leaves a program without capture devices
COMPONENT_LIST='quakelive_steam.exe,quake4.exe'
components_missing() { # <folder>: what is wrong with it, or nothing
  local dir=$1 f
  for f in $COMPONENT_UNIX $COMPONENT_PE32 SERIAL STAMP; do
    [[ -f "$dir/$f" ]] || { print -r -- "no $f"; return 0; }
  done
  has_text() { LC_ALL=C grep -q -a -F -- "$2" "$dir/$1"; }
  has_text winemac.so libglmt.dylib || { print -r -- "winemac.so has no glmt glue (patches/wine/0001)"; return 0; }
  has_text winemac.so 'fullscreen space' || { print -r -- "winemac.so has no full-screen Space (patches/wine/0003)"; return 0; }
  has_text winemac.so "$COMPONENT_LIST" || { print -r -- "winemac.so's list of programs lacks Quake 4 (patches/wine-q4/0006)"; return 0; }
  has_text winemac.so WINE_GLMT_RAW_MOUSE || { print -r -- "winemac.so has no raw mouse moves (patches/wine-q4/0006)"; return 0; }
  has_text opengl32.so WINE_GLMT_BATCH || { print -r -- "opengl32.so has no batching (patches/wine/0004)"; return 0; }
  has_text opengl32.so "$COMPONENT_LIST" || { print -r -- "opengl32.so's list of programs lacks Quake 4 (patches/wine-q4/0005)"; return 0; }
  has_text opengl32.so WINE_GLMT_BATCH_IDTECH4 || { print -r -- "opengl32.so has no table for id Tech 4 (patches/wine-q4/0005)"; return 0; }
  has_text winecoreaudio.so WINE_COREAUDIO_NO_CAPTURE || { print -r -- "winecoreaudio.so lists capture devices for every program (patches/wine-q4/0007)"; return 0; }
  [[ "$(<"$dir/SERIAL")" == <-> ]] || { print -r -- "SERIAL is not a number"; return 0; }
  return 0
}
engine_serial() { # the serial number of the components in the engine, 0 for none
  local n=""
  [[ ! -f "$ENGINE/.components" ]] || n=$(sed -n 's/^serial //p' "$ENGINE/.components" | head -1)
  [[ "$n" == <-> ]] && print -r -- "$n" || print -r -- 0
}
# components_state <folder>: this app's components against the engine's
#   missing   the folder is not a whole set
#   none      the engine has none: they go in
#   old       the engine's are older: they go in
#   ok        the engine has these, or newer ones from another app: nothing to do
#   differ    the same number and other files: a development build. They go in only by repair
components_state() {
  local dir=$1 mine theirs
  [[ -z "$(components_missing "$dir")" ]] || { print -r -- missing; return; }
  mine=$(<"$dir/SERIAL") theirs=$(engine_serial)
  if (( theirs == 0 )) || ! glmt_installed; then print -r -- none
  elif (( mine > theirs )); then print -r -- old
  elif (( mine == theirs )) && ! cmp -s "$dir/STAMP" <(sed '1d' "$ENGINE/.components"); then print -r -- differ
  else print -r -- ok; fi
}
# components_apply <folder>: the six files into the engine, the engine's own kept once as
# <file>.stock. Never under a running session: its processes have the old files mapped.
components_apply() {
  local dir=$1 f to what
  what=$(components_missing "$dir")
  [[ -z "$what" ]] || { print -r -- "the components in $dir are not whole: $what" >&2; return 1; }
  for f in $COMPONENT_UNIX $COMPONENT_PE32; do
    to=$UNIX_DIR; (( ${COMPONENT_PE32[(I)$f]} )) && to=$PE32_DIR
    [[ "$f" == libglmt.dylib || -f "$to/$f.stock" || ! -f "$to/$f" ]] || cp -p "$to/$f" "$to/$f.stock"
    cp -f "$dir/$f" "$to/$f.new"
    if [[ "$(uname -s)" == Darwin && "$f" != *.dll ]]; then
      xattr -d com.apple.quarantine "$to/$f.new" 2>/dev/null || true
      # macOS runs arm64 code only if it is signed: ad hoc, as the engine's own libraries are
      codesign --force --sign - "$to/$f.new" 2>/dev/null
    fi
    mv -f "$to/$f.new" "$to/$f"
  done
  { print -r -- "serial $(<"$dir/SERIAL")"; cat "$dir/STAMP"; } >"$ENGINE/.components"
}

# --- a session's environment --------------------------------------------------------------------
# One Steam starts every Wine game, so a session has one environment and nothing in it is for
# one game: what a game needs that the other must not get is in the engine's components, by the
# program's name (the mouse and the capture devices of Quake 4, each game's batching table,
# glmt's row). The switches that would override those for every program of the session are
# never passed on, whatever the caller's environment holds.
#   QOM_HUD=on       Metal's performance HUD on the games
#   QOM_STATS=N      a statistics line in glmt's log every N frames
# platform_env fills E (the variables) and U (what is taken out of the caller's environment);
# it writes nothing. platform_rules writes the session's compatdb file: before Wine starts.
platform_env() {
  local name
  U=()
  for name in ${(k)parameters[(R)*export*]}; do
    case "$name" in WINE*|GLMT_*|DYLD_*) U+=(-u "$name") ;; esac
  done
  E=(
    "WINEPREFIX=$BOTTLE"
    "WINEDEBUG=-all"
    "WINEDLLOVERRIDES=winemenubuilder.exe=d"
    "WINEMSYNC=1"
    "GLMT_LOG=$LOGS/glmt-%p.log"
    "GLMT_PRESENT=async"
    "WINE_GLMT_BATCH=1"
    "WINE_GLMT_FULLSCREEN_SPACE=1"
    "WINE_COMPATDB_FILE=$WORK/compatdb.rules"
  )
  [[ "${QOM_STATS:-}" != <-> ]] || E+=("GLMT_STATS=$QOM_STATS")
  return 0
}
platform_rules() {
  local name
  mkdir -p "$WORK"
  {
    if [[ "${QOM_HUD:-off}" == on ]]; then
      for name in $QOM_GAMES; do [[ "${G_KIND[$name]}" != wine ]] || print -r -- "exe=${G_EXE[$name]};metal_hud=true"; done
    fi
  } >"$WORK/compatdb.rules"
}
platform_wine() { platform_env; platform_rules; env "${U[@]}" "${E[@]}" "$ENGINE/bin/wine" "$@"; }   # waits, output here

# --- what runs ----------------------------------------------------------------------------------
# game_process <game>: a process of that Wine game is there, by the name Wine gives it. On a Mac
# with a second bottle (QL on Mac 0.1.0's) this also sees that bottle's game; the callers ask
# session_here first.
game_process() { [[ -n "$(ps -axww -o command= 2>/dev/null | grep -i "[\\\\/]${${G_EXE[$1]}%.*}\\.exe" || true)" ]]; }
steam_process() { [[ -n "$(ps -axww -o command= 2>/dev/null | grep -i '[\\/]steam\.exe' || true)" ]]; }
session_here() { bottle_running; }   # (common.zsh: a wineserver of this folder's engine)
# any_wine: a wineserver of any engine on this Mac. The moves refuse on it: they must not take a
# prefix from under a session they cannot see into.
any_wine() { [[ -n "$(ps -axww -o comm= 2>/dev/null | grep 'wineserver$' || true)" ]]; }
# steam_downloading: Steam's own record, a game's manifest whose StateFlags say it is not fully
# installed (4) or that an update runs (256 running, 1024 started, 131072 validating, 524288
# preallocating, 1048576 downloading, 2097152 staging, 4194304 committing). On the careful side:
# an install that was abandoned half way counts, so nothing quits Steam by itself beside one.
steam_downloading() {
  local f flags
  for f in "$STEAM_DIR"/steamapps/appmanifest_*.acf(N); do
    flags=$(sed -n 's/^[[:space:]]*"StateFlags"[[:space:]]*"\([0-9]*\)".*/\1/p' "$f" | head -1)
    [[ "$flags" == <-> ]] && (( (flags & 4) == 0 || (flags & (256|1024|131072|524288|1048576|2097152|4194304)) )) && return 0
  done
  return 1
}

# --- the apps that are open ---------------------------------------------------------------------
# Each open app leaves run/<name> with its process id; a file whose process has gone is nothing
# (an app that crashed must not keep Steam alive). Steam is asked to quit when the last app
# closes and no game runs.
apps_open() { # the names of the apps that are open
  local f pid
  for f in "$RUN"/*.app(N); do
    pid=$(<"$f")
    if [[ "$pid" == <-> ]] && kill -0 "$pid" 2>/dev/null; then print -r -- "${f:t:r}"; else rm -f "$f"; fi
  done
}
