# Shared paths, pins and Wine environment for the QL on Mac scripts. Sourced, not run.
#
# Everything the scripts make lives in work/ (ignored): the engine, the bottle, staged builds,
# downloads and logs. QL_WORK moves it elsewhere.

ROOT="${${(%):-%x}:A:h:h}"
WORK="${QL_WORK:-$ROOT/work}"
ENGINE="${QL_ENGINE:-$WORK/engine}"   # the unpacked Wine (its bin/, lib/, share/); QL_ENGINE: another copy of it
BOTTLE="$WORK/bottle"
DOWNLOADS="${QL_DOWNLOADS:-$WORK/downloads}"   # the app keeps these two outside WORK (app/src/qlom.zsh)
LOGS="${QL_LOGS:-$WORK/logs}"
STAGE="$WORK/stage"         # builds of mine that wait to go into the engine

# The engine: athei's Mach9 0.4.0, an arm64 Wine 11.21 that runs x86 Windows code with FEX. Nothing
# in it is x86_64 macOS code, so it needs no Rosetta. Quake Live is 32-bit: its code runs under
# FEX's WoW64 half (xtajit.dll, libwow64fex.so), and every OpenGL call crosses from Wine's i386
# opengl32.dll into the arm64 unix side. Bump the URL, the size, the checksum and the commit together.
ENGINE_NAME=mach9-v0.4.0
ENGINE_URL=https://github.com/athei/mach9/releases/download/v0.4.0/wine-v0.4.0-macos-arm64.tar.xz
ENGINE_SIZE=131698496
ENGINE_SHA256=3b81aac9b93d5652872673b400769ec525f3bc2f1f7e2ec82c9f851d0a0db05d
# athei/wine's commit it was built from (wine-11.21-54): patches/wine applies to it
ENGINE_WINE=501796b0ed15759127c2a5f415d31570cdee34f3
UNIX_DIR="$ENGINE/lib/wine/aarch64-unix"

# My three files in the engine's unix folder:
#   winemac.so     the engine's Mac driver with patches/wine (it hands Quake Live's OpenGL to glmt)
#   libglmt.dylib  glmt/, OpenGL 1.x on Metal
#   win32u.so      the engine's with patches/wine: a negative number in a font's matrix keeps its
#                  sign (without it the game's menu, a web page, has dashes for text)
# scripts/install-glmt.zsh puts them there from STAGE and keeps the engine's own as <file>.stock. Without them the engine would give Quake Live Mesa's OpenGL (Zink on a Vulkan
# driver on Metal), which this project exists to avoid: scripts/ql.zsh then starts neither Steam
# nor the game.
GLMT_FILES=(winemac.so win32u.so libglmt.dylib)

# Quake Live is Steam app 282440
QL_APPID=282440
QL_EXE_NAME=quakelive_steam.exe
QL_FPS="${QL_FPS:-250}"
STEAM_SETUP_URL=https://cdn.akamai.steamstatic.com/client/installer/SteamSetup.exe
STEAM_DIR="$BOTTLE/drive_c/Program Files (x86)/Steam"
STEAM_EXE='C:\Program Files (x86)\Steam\steam.exe'
QL_DIR="$STEAM_DIR/steamapps/common/Quake Live"

say() { print -r -- "[ql] $*"; }
die() { print -r -- "[ql] $*" >&2; exit 1; }
# (sha256sum where there is one: macOS has it in /sbin, a program of its own, and its shasum is a
# Perl script; an older system without it falls back to that)
sha256_of() { { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1"; else shasum -a 256 "$1"; fi; } 2>/dev/null | cut -d' ' -f1; }

mac_only() { [[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || die "this runs on the Apple Silicon Mac, not on $(uname -s) $(uname -m)"; }
engine_ok() { [[ -x "$ENGINE/bin/wine" && "$(cat "$ENGINE/.ql-engine" 2>/dev/null)" == "$ENGINE_SHA256" ]]; }
need_engine() { engine_ok || die "no engine in $ENGINE: run scripts/setup-engine.zsh"; }
need_bottle() { [[ -f "$BOTTLE/system.reg" ]] || die "no bottle in $BOTTLE: run scripts/create-bottle.zsh"; }
# a Wine session runs on this engine: its wineserver, told by the executable's path (Wine rewrites
# the names of its other processes to C:\...\name.exe)
# (no grep -q after a pipe anywhere in these scripts: it ends at its first match, the command
# before it dies of SIGPIPE, and under pipefail the pipeline then fails exactly when it matched)
# (a wineserver of any engine under WORK counts: with QL_ENGINE a second copy of the engine serves the same bottle)
bottle_running() { [[ -n "$(ps -axww -o comm= 2>/dev/null | awk -v e="$ENGINE/" -v w="$WORK/" '(index($0, e) || index($0, w)) && /wineserver$/' || true)" ]]; }
# the game's process is there (by the name Wine gives it)
game_running() { [[ -n "$(ps -axww -o command= 2>/dev/null | grep -i "[\\\\/]${QL_EXE_NAME:r}\\.exe" || true)" ]]; }

# glmt_installed: both files are in the engine, and its Mac driver is the patched one
glmt_installed() {
  [[ -f "$UNIX_DIR/libglmt.dylib" && -f "$UNIX_DIR/winemac.so" ]] || return 1
  grep -q -a 'libglmt.dylib' "$UNIX_DIR/winemac.so"
}
need_glmt() { glmt_installed || die "glmt is not in the engine, so Quake Live would get the engine's own OpenGL: run scripts/install-glmt.zsh"; }

# ql_env: the environment of every Wine process of the bottle, in the array E.
#   GLMT_BACKEND   metal (default) or null: null draws nothing, to measure what the game, FEX and
#                  Wine's call path cost without Metal
#   GLMT_STATS     N: a line in the log every N frames (fps, OpenGL calls, draws and vertices a frame)
#   GLMT_DEBUG     1: glmt logs OpenGL errors with the entry point, contexts, surfaces, textures
#   GLMT_TRACE     "30 400": the frames in which glmt logs every OpenGL entry point by name
#   GLMT_PRESENT   how frames reach the display when the game wants no vsync: async (the
#                  scripts' default, below), tear (glmt's own default:
#                  every frame at once, never waiting, with tearing), mailbox (one frame per
#                  refresh with display sync on: a refresh late, and it juddered three times),
#                  wait (every frame, waiting for the display), async (as tear, with a thread
#                  of glmt's own taking the display's buffers: the game never waits for them)
#   GLMT_PRESENT_LEAD  mailbox: milliseconds before a refresh by which a frame is presented
#                  (default: one refresh and a learned margin)
#   GLMT_FLIP_TRACE    a file that gets every flip, swap and display link callback as a line
#                  (an absolute path)
#   GLMT_PROFILE   1: every OpenGL call reads the clock, and the statistics get a "profile" line:
#                  how long a frame's OpenGL part takes, what one call costs to make from the
#                  game's side, and how much of a frame the game computes between calls
#   GLMT_LOG       glmt's log file (default: work/logs/glmt.log)
#   QL_BATCH       1 (default; 0: off): the game's OpenGL calls cross to Wine's 64-bit side in batches, one
#                  crossing per draw (patches/wine/0004: WINE_GLMT_BATCH; wine.log says so).
#                  Only with the patched opengl32 pair in the engine: scripts/opengl32.zsh
#   QL_SPACE       1 (default; 0: off): the game's fullscreen window takes a full-screen Space of its own
#                  (patches/wine/0003: WINE_GLMT_FULLSCREEN_SPACE for the Mac driver; wine.log
#                  gets "winemac: fullscreen space: ..." lines that say what the driver did)
#   FPS_HUD        on: Metal's performance HUD on the game
#   QL_GLMT_EXE    the programs whose OpenGL is glmt's, as file names with commas between them
#                  (patches/wine/0001: WINE_GLMT_EXE). Without it only quakelive_steam.exe. It
#                  replaces the list, so name Quake Live too if the session is to start it:
#                  QL_GLMT_EXE=quake2.exe,quakelive_steam.exe
#   QL_GLMT_LIB    another libglmt.dylib than the engine's, as an absolute path (WINE_GLMT_LIB):
#                  a build of glmt can be tried without putting it into the engine
# Variables of the engine's compatdb that would change what every process does are taken out, as
# GW2 on Mac's backend does.
ql_env() {
  E=(
    "WINEPREFIX=$BOTTLE"
    "WINEDEBUG=${WINEDEBUG:--all}"
    "WINEDLLOVERRIDES=winemenubuilder.exe=d"
    "WINEMSYNC=1"
    "GLMT_LOG=${GLMT_LOG:-$LOGS/glmt.log}"
  )
  # QL_NOAUDIO=1: the session's processes get no audio driver (a look or a test that needs no
  # sound): nothing of CoreAudio is touched, so no microphone is opened and a headset stays in
  # the profile it is in.
  [[ "${QL_NOAUDIO:-0}" != 1 ]] || E[${E[(i)WINEDLLOVERRIDES=*]}]="WINEDLLOVERRIDES=winemenubuilder.exe=d;winecoreaudio.drv=d"
  [[ -z "${GLMT_BACKEND:-}" ]] || E+=("GLMT_BACKEND=$GLMT_BACKEND")
  [[ -z "${GLMT_STATS:-}" ]] || E+=("GLMT_STATS=$GLMT_STATS")
  [[ -z "${GLMT_DEBUG:-}" ]] || E+=("GLMT_DEBUG=$GLMT_DEBUG")
  [[ -z "${GLMT_TRACE:-}" ]] || E+=("GLMT_TRACE=$GLMT_TRACE")
  # The defaults since 2026-11-22, after a duel on each: a presenter
  # thread of glmt's own, the game's window in a Space of its own, OpenGL calls in batches.
  # GLMT_PRESENT=tear, QL_SPACE=0 and QL_BATCH=0 give the old ways back, one by one.
  E+=("GLMT_PRESENT=${GLMT_PRESENT:-async}")
  [[ -z "${GLMT_PRESENT_LEAD:-}" ]] || E+=("GLMT_PRESENT_LEAD=$GLMT_PRESENT_LEAD")
  [[ -z "${GLMT_FLIP_TRACE:-}" ]] || E+=("GLMT_FLIP_TRACE=$GLMT_FLIP_TRACE")
  [[ -z "${GLMT_PROFILE:-}" ]] || E+=("GLMT_PROFILE=$GLMT_PROFILE")
  [[ -z "${GLMT_ONE_ON_ITS_WAY:-}" ]] || E+=("GLMT_ONE_ON_ITS_WAY=$GLMT_ONE_ON_ITS_WAY")
  [[ -z "${GLMT_KEEP_DEPTH:-}" ]] || E+=("GLMT_KEEP_DEPTH=$GLMT_KEEP_DEPTH")
  [[ "${QL_SPACE:-1}" != 1 ]] || E+=("WINE_GLMT_FULLSCREEN_SPACE=1")
  [[ "${QL_BATCH:-1}" != 1 ]] || E+=("WINE_GLMT_BATCH=1")
  [[ -z "${QL_GLMT_EXE:-}" ]] || E+=("WINE_GLMT_EXE=$QL_GLMT_EXE")
  [[ "${QL_RAW_MOUSE:-0}" != 1 ]] || E+=("WINE_GLMT_RAW_MOUSE=1")
  [[ "${QL_HOLD_POINTER:-0}" != 1 ]] || E+=("WINE_GLMT_HOLD_POINTER=1")
  [[ "${QL_RECENTER_POINTER:-0}" != 1 ]] || E+=("WINE_GLMT_RECENTER_POINTER=1")
  [[ "${QL_NO_CAPTURE:-0}" != 1 ]] || E+=("WINE_COREAUDIO_NO_CAPTURE=1")
  [[ -z "${QL_GLMT_LIB:-}" ]] || E+=("WINE_GLMT_LIB=$QL_GLMT_LIB")
  # My rules for the engine's compatdb, on top of its built-in ones (wine.log says per process what
  # each rule did): Metal's HUD on the game with FPS_HUD=on.
  {
    [[ "${FPS_HUD:-off}" != on ]] || print -r -- "exe=$QL_EXE_NAME;metal_hud=true"
  } >"$WORK/compatdb.rules"
  E+=("WINE_COMPATDB_FILE=$WORK/compatdb.rules")
  return 0
}

# native_resolution: the main display's size in the pixels Wine's Retina mode counts in (the
# backing store: twice what "UI Looks like" says, or the panel's own where macOS does not scale),
# as WIDTHxHEIGHT. A game at exactly this size is fullscreen without a change of display mode.
native_resolution() {
  system_profiler SPDisplaysDataType 2>/dev/null | awk '
    /Resolution:/ { panel = $2 "x" $4; ui = "" }
    /UI Looks like:/ { ui = ($4 * 2) "x" ($6 * 2) }
    /Main Display: Yes/ { print (ui != "" ? ui : panel); found = 1; exit }
    END { if (!found && panel != "") print (ui != "" ? ui : panel) }'
}
UNSET=(-u WINELOADER -u WINESERVER -u WINEDLLPATH -u DYLD_FALLBACK_LIBRARY_PATH
  -u WINE_COMPATDB -u WINE_COMPATDB_FILE -u WINE_LARGE_ADDRESS_AWARE -u WINE_PROF_SERVICE
  -u WINE_GLMT -u WINE_GLMT_EXE -u WINE_GLMT_LIB -u WINE_GLMT_FULLSCREEN_SPACE -u WINE_GLMT_BATCH
  -u GLMT_PROGRAM)   # (glmt/src/game.c: a native tool's override of the program's name, never a Wine session's)

# wine_cmd <args...>: Wine in the bottle, waiting for it, output to the terminal
wine_cmd() { ql_env; env "${UNSET[@]}" "${E[@]}" "$ENGINE/bin/wine" "$@"; }
# wine_wait: until the bottle's session has ended
wine_wait() { WINEPREFIX="$BOTTLE" "$ENGINE/bin/wineserver" -w; }
# wine_stop: end the bottle's session
wine_stop() { WINEPREFIX="$BOTTLE" "$ENGINE/bin/wineserver" -k 2>/dev/null || true; wine_wait 2>/dev/null || true; }

# A Focus while a game is played (since 2026-11-23 21:01). Anything macOS
# draws over the game's full-screen Space, a notification banner above all, makes the window server
# composite the game: 60 frames a second, 50 ms late, for 4 to 5 s a banner. Two Shortcuts of the
# player's own turn the Focus on and off (each one "Set Focus" action); a script runs them by name.
# QL_FOCUS=0 leaves the Focus alone. A missing Shortcut is said once and never fails a start.
QL_FOCUS_ON="${QL_FOCUS_ON:-Quake Focus On}"
QL_FOCUS_OFF="${QL_FOCUS_OFF:-Quake Focus Off}"
focus_run() {
  [[ "${QL_FOCUS:-1}" == 1 && "$(uname -s)" == Darwin ]] || return 0
  command -v shortcuts >/dev/null 2>&1 || return 0
  if ! shortcuts list 2>/dev/null | grep -qxF -- "$1"; then
    say "no Shortcut named \"$1\" in the Shortcuts app: the Focus is left as it is (QL_FOCUS=0 silences this)"
    return 0
  fi
  shortcuts run "$1" </dev/null >/dev/null 2>&1 || say "the Shortcut \"$1\" did not run"
  return 0
}
# A Focus that was on before the start is the player's own and is left alone: macOS keeps the Focus that
# was turned on by hand or by a Shortcut in ~/Library/DoNotDisturb/DB/Assertions.json, as
# data[0].storeAssertionRecords (read 2026-11-23 on macOS 27 with none on: the key is absent
# then; that it is there while one is on is the layout other tools read, not seen here). A Focus
# that a schedule turned on is not in that file: such a one would be turned off at the end.
# What this start turned on is noted in $LOGS/focus-on, and only then does the end turn it off.
# (Read with the shell's own tools: a player's Mac may have no Python. The file is JSON; a Focus
# that is on is a storeAssertionRecords list with something in it. QL_FOCUS_FILE: another file,
# for a test.)
focus_active() {
  local file="${QL_FOCUS_FILE:-$HOME/Library/DoNotDisturb/DB/Assertions.json}"
  [[ -r "$file" ]] || return 1
  [[ -n "$(tr -d ' \t\r\n' <"$file" 2>/dev/null | LC_ALL=C grep -o '"storeAssertionRecords":\[[^]]' | head -1)" ]]
}
focus_on() {
  [[ "${QL_FOCUS:-1}" == 1 && "$(uname -s)" == Darwin ]] || return 0
  if focus_active; then
    rm -f "$LOGS/focus-on"
    say "a Focus is on already: left as it is, now and when the game ends"
    return 0
  fi
  mkdir -p "$LOGS"
  : >"$LOGS/focus-on"
  focus_run "$QL_FOCUS_ON"
}
focus_off() {
  [[ -e "$LOGS/focus-on" ]] || return 0
  rm -f "$LOGS/focus-on"
  focus_run "$QL_FOCUS_OFF"
}
# focus_off_after NAME.exe: the Focus goes off once the game's process has come and gone (it is
# given five minutes to appear). A process left behind, so that the command that started the game
# may return; it only runs the Shortcut, and only if it exists.
focus_off_after() {
  [[ "${QL_FOCUS:-1}" == 1 && "$(uname -s)" == Darwin ]] || return 0
  command -v shortcuts >/dev/null 2>&1 || return 0
  [[ -e "$LOGS/focus-on" ]] || return 0
  ( mark="$LOGS/focus-on" nohup zsh -c 'exe=$1 off=$2 n=0
      seen() { ps -axww -o command= 2>/dev/null | grep -qi "[\\\\/]${exe:r}\\.exe"; }
      until seen; do sleep 2; (( (n += 2) < 300 )) || break; done
      while seen; do sleep 2; done
      [[ -e "$mark" ]] || exit 0
      rm -f "$mark"
      shortcuts list 2>/dev/null | grep -qxF -- "$off" && shortcuts run "$off" </dev/null >/dev/null 2>&1' \
      _ "$1" "$QL_FOCUS_OFF" </dev/null >/dev/null 2>&1 & )
}

# One watcher for a game's session (2026-11-24). A process on a timer beside a running game is
# what cost Quake Live frames (two menu bar apps of the player's), so what has to happen when a
# game has gone is one process's work, and that process does not look for the game while it
# runs: it blocks on the game's own process.
#   game_pids NAME.exe      the process ids of that Windows program (by its command line as Wine
#                           writes it: ...\NAME.exe; pgrep, which leaves itself out)
#   wait_gone PID           returns when that process has gone. On a Mac it blocks in macOS's
#                           own caffeinate -w PID (no timer of ours; the Mac does not idle-sleep
#                           under it, as under any game). Elsewhere it looks every five seconds.
#   watch_game NAME.exe [EVERY [LIMIT]]
#                           returns when the program has come and gone: it is looked for every
#                           EVERY seconds (5) for at most LIMIT seconds (300) until it is there,
#                           then blocked on. An engine that starts itself anew (a mod's reload)
#                           is waited for again. WATCHED is "came" or "never" afterwards (a
#                           variable and not a line: the caller stays one process).
game_pids() { pgrep -i -f -- "[\\\\/]${1%.*}\\.exe( |\$)" 2>/dev/null || true; }
# watcher_runs SCRIPT WORDS: a process whose command line ends with exactly "SCRIPT WORDS" is
# there (a watcher of this very script: another folder's, a test's beside an install, is not it)
watcher_runs() {
  local p
  for p in $(pgrep -f -- "${2##* }\$" 2>/dev/null || true); do
    [[ "$(ps -o command= -p $p 2>/dev/null)" != *"$1 $2" ]] || return 0
  done
  return 1
}
wait_gone() {
  [[ "$(uname -s)" != Darwin ]] || caffeinate -w "$1" 2>/dev/null || true
  while kill -0 "$1" 2>/dev/null; do sleep 5; done
}
watch_game() {
  local exe=$1 every=${2:-5} limit=${3:-300} n=0 pid pids=()
  while :; do
    pids=($(game_pids "$exe"))
    (( $#pids == 0 )) || break
    (( n < limit )) || { WATCHED=never; return 0; }
    sleep $every
    (( n += every ))
  done
  while (( $#pids )); do
    for pid in $pids; do wait_gone $pid; done
    sleep 3
    pids=($(game_pids "$exe"))
  done
  WATCHED=came
}
