#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"

export Q1M_FIRSTSTART=0
unset Q1M_BUNDLE Q1M_BUNDLE_ID Q1M_BUNDLE_NAME Q1M_APP Q1M_APP_VERSION Q1M_WORK Q1M_SRC Q1M_SDL Q1M_BUILD Q1M_BIN \
      Q1M_GAME Q1M_HOME Q1M_DIR Q1M_BASEDIR Q1M_SEED_DIR Q1M_FEED_URL Q1M_ED_PUBLIC_KEY Q1M_SPARKLE \
      Q1M_EXTRA_BOTTLES Q1M_STEAM_NATIVE Q1M_DEPOT_DIR Q1M_FPS Q1M_FPS_IN_ARGS Q1M_LAUNCH_ARGS \
      Q1M_DEBUG Q1M_STATS Q1M_FLIP_TRACE MTL_HUD_ENABLED Q1M_SPACE Q1M_WINDOW Q1M_VIDEO Q1M_BUILD_LOCK Q1M_OPEN \
      Q1M_SIGN_IDENTITY Q1M_ENTITLEMENTS Q1M_NQUAKE_URL Q1M_NQUAKE_LIST \
      Q1M_COLLECT_SKIP_SYS Q1M_COLLECT_USER Q1M_COLLECT_FULLNAME Q1M_COLLECT_HOSTNAME Q1M_SCREEN_LIMIT \
      QL_WORK QL_LOGS QL_DOWNLOADS QL_FPS QOM_LOGS QOM_ROOT QOM_SHARED QOM_GAME_DIR \
      IW_WORK Q1M_SP_FLAVOR Q1M_SP_GAME APPLAUNCHER_PROFILE

portable=1
if [[ "${1:-}" == --darwin ]]; then
  [[ "$(uname -s)" == Darwin ]] || { print -u2 -r -- "--darwin runs the macOS part of this test on a Mac"; exit 1; }
  portable=0
  shift
fi

box="${1:-${TMPDIR:-/tmp}/q1-metal bundle test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/user home"
mkdir -p "$HOME"
export QL_WORK="$box/work dir"

q1m="$QL_WORK/q1-metal"
iw_real="$repo/work/iw-metal/build"
iw="$QL_WORK/iw-metal/build"
notices=(${(f)"$(sed -n '/^### Quake: Ironwail$/,/^## /s/^|.*| `\(.*\.txt\)` |$/\1/p' "${repo:h:h}/LICENSING.md")"})
mkdir -p "$iw/licenses"
for n in $notices; do print -r -- "$n" >"$iw/licenses/$n"; done
print -r -- "ironwail v0.8.2 (test), iwmtl test" >"$iw/VERSION"
q() { "$here/q1-metal.zsh" "$@" 2>&1; }
value() { q source | sed -n "s/^$1=//p"; }

checks=0 failures=0
ok() {
  local what=$1; shift
  checks=$((checks + 1))
  if "$@" >/dev/null 2>&1; then
    print -r -- "ok   $what"
  else
    failures=$((failures + 1))
    print -r -- "FAIL $what"
  fi
}
is() {
  checks=$((checks + 1))
  if [[ "$2" == "$3" ]]; then
    print -r -- "ok   $1"
  else
    failures=$((failures + 1))
    print -r -- "FAIL $1: got '$2', wanted '$3'"
  fi
}
has() { [[ "$1" == *"$2"* ]]; }
line() { print -r -- "$1" | grep -qxF -- "$2"; }
pl() { sed -n "s|.*<key>$1</key><string>\([^<]*\)</string>.*|\1|p" "$2"; }

pak() {
  python3 -c 'import struct, sys
names = [n.encode() for n in sys.argv[2:]]
body = b"x" * 64 * len(names)
d = b"".join(n.ljust(56, b"\0") + struct.pack("<ii", 12 + 64 * i, 64) for i, n in enumerate(names))
open(sys.argv[1], "wb").write(b"PACK" + struct.pack("<ii", 12 + len(body), len(d)) + body + d)' "$@"
}

cat >"$box/ezquake.stand-in" <<'GAME'
#!/bin/sh
echo "HOME=$HOME"
echo "Q1M_PRESENT=$Q1M_PRESENT"
echo "Q1M_ONE_ON_ITS_WAY=$Q1M_ONE_ON_ITS_WAY"
echo "Q1M_DEBUG=$Q1M_DEBUG"
echo "Q1M_STATS=$Q1M_STATS"
echo "Q1M_FLIP_TRACE=$Q1M_FLIP_TRACE"
echo "MTL_HUD_ENABLED=$MTL_HUD_ENABLED"
echo "Q1M_METALLIB=$Q1M_METALLIB"
echo "SDL_SPACES=$SDL_VIDEO_MAC_FULLSCREEN_SPACES"
echo "QOM_GAME_DIR=$QOM_GAME_DIR"
echo "Q1M_GAME=$Q1M_GAME"
echo "QOM_LOGS=$QOM_LOGS"
echo "FOLDER=$APPLAUNCHER_FOLDER"
prev=
for a in "$@"; do
  echo "arg=$a"
  case "$prev" in -basedir|vid_fullscreen|vid_usedesktopres|vid_win_width|vid_win_height|+cl_maxfps|vid_hwgammacontrol|developer)
    echo "kv:${prev#+}=$a"
    ;;
  esac
  prev=$a
done
GAME
chmod +x "$box/ezquake.stand-in"
install_standin() {
  cp "$box/ezquake.stand-in" "$1/Contents/MacOS/ezquake"
  chmod +x "$1/Contents/MacOS/ezquake"
}

cat >"$box/q1-sp.stand-in" <<'GAME'
#!/bin/sh
echo "HOME=$HOME"
echo "Q1M_GAME=$Q1M_GAME"
echo "Q1M_METALLIB=$Q1M_METALLIB"
echo "Q1M_PRESENT=$Q1M_PRESENT"
echo "SDL_SPACES=$SDL_VIDEO_MAC_FULLSCREEN_SPACES"
for a in "$@"; do echo "arg=$a"; done
GAME
chmod +x "$box/q1-sp.stand-in"

cat >"$box/qw.lines" <<'CONF'
run ezquake
env Q1M_GAME=${QOM_GAME_DIR}/game
env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1
env Q1M_PRESENT=async
env Q1M_ONE_ON_ITS_WAY=1
env Q1M_METALLIB=${APPLAUNCHER_FOLDER}/../Resources/q1mtl.metallib
home ${QOM_GAME_DIR}/home
log ${QOM_LOGS}/q1-metal.log
need ${Q1M_GAME}/id1/pak0.pak|Quake has no game data yet.
arg -basedir
arg ${Q1M_GAME}
arg-unless Q1M_VIDEO +set
arg-unless Q1M_VIDEO vid_fullscreen
arg-unless Q1M_VIDEO 1
arg-unless Q1M_VIDEO +set
arg-unless Q1M_VIDEO vid_usedesktopres
arg-unless Q1M_VIDEO 1
args-env Q1M_VIDEO
arg-unless Q1M_FPS_IN_ARGS +cl_maxfps
arg-unless Q1M_FPS_IN_ARGS ${Q1M_FPS:-308}
args-env Q1M_LAUNCH_ARGS
arg +set
arg vid_hwgammacontrol
arg 0
arg-alone +menu_main
CONF
cat >"$box/sp.lines" <<'CONF'
run ../Helpers/q1-sp
need ${QOM_GAME_DIR}/sp/data|Quake single player has no game data yet.
home ${QOM_GAME_DIR}/sp/home
log ${QOM_LOGS}/q1-metal-sp.log
env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1
arg run
arg ${QOM_GAME_DIR}/sp
arg ${Q1M_SP_FLAVOR}
arg ${Q1M_SP_GAME}
arg ${APPLAUNCHER_FOLDER}/ironwail
arg -fullscreen
CONF
shared_env='env QOM_GAME_DIR=${Q1M_DIR:-${HOME}/Library/Application Support/Quakes on Mac/games/quake-metal}
env QOM_LOGS=${HOME}/Library/Logs/Quakes on Mac'
window_lines='env QL_WORK=${HOME}/Library/Application Support/Quakes on Mac
env QL_DOWNLOADS=${HOME}/Library/Caches/Quakes on Mac/downloads
env Q1M_APP=${APPLAUNCHER_FOLDER}/../..
window FirstStart
env APPLAUNCHER_WINDOW=1
log ${QOM_LOGS}/q1-metal.log'
update_lines='env QOM_UPDATE_AVAILABLE=${HOME}/Library/Caches/Quakes on Mac/updates/quake-metal.available
window-if ${QOM_UPDATE_AVAILABLE}
daily ${HOME}/Library/Caches/Quakes on Mac/updates/quake-metal.checked|FirstStart --check-updates'
before_line='before ${APPLAUNCHER_FOLDER}/../Resources/scripts/q1-metal.zsh|daily-check|${HOME}/Library/Caches/Quakes on Mac/updates/quake-metal.checked|${APPLAUNCHER_FOLDER}/FirstStart'
conf_is() { is "$1" "$(tail -n +2 "$2")" "$3"; }

sp_starts() {
  local what=$1 bundle=$2 root="$box/sp starts/$1" out code
  local -a env=(PATH="$PATH" HOME="$box/sp home" APPLAUNCHER_NO_ALERT=1 APPLAUNCHER_NO_DAILY=1 APPLAUNCHER_PLAY=1
    APPLAUNCHER_PROFILE=sp QOM_GAME_DIR="$root/player dir" QOM_LOGS="$root/my logs"
    Q1M_LAUNCH_ARGS="+cl_maxfps 231 -condebug" Q1M_FPS=231 Q1M_FPS_IN_ARGS=1 Q1M_VIDEO="+set vid_fullscreen 0")
  cp "$box/q1-sp.stand-in" "$bundle/Contents/Helpers/q1-sp"
  mkdir -p "$root/player dir/game/id1"
  : >"$root/player dir/game/id1/pak0.pak"
  out=$(env -i $env Q1M_SP_FLAVOR=classic Q1M_SP_GAME=id1 "$bundle/Contents/MacOS/launch" 2>&1); code=$?
  ok "$what single player refuses without its own data, whatever QuakeWorld has" eval '(( code == 1 )) && has "$out" "Quake single player has no game data yet."'
  mkdir -p "$root/player dir/sp/data"
  out=$(env -i $env Q1M_SP_GAME=id1 "$bundle/Contents/MacOS/launch" 2>&1); code=$?
  ok "$what single player refuses without a flavor" eval '(( code == 1 )) && has "$out" "(Q1M_SP_FLAVOR)"'
  out=$(env -i $env Q1M_SP_FLAVOR=classic "$bundle/Contents/MacOS/launch" 2>&1); code=$?
  ok "$what single player refuses without a game" eval '(( code == 1 )) && has "$out" "(Q1M_SP_GAME)"'
  env -i $env Q1M_SP_FLAVOR=rerelease Q1M_SP_GAME=my-mod "$bundle/Contents/MacOS/launch" -noudp >/dev/null 2>&1
  is "$what single player gets only its own args, home and environment" "$(grep -v '^=== ' "$root/my logs/q1-metal-sp.log")" "HOME=$root/player dir/sp/home
Q1M_GAME=
Q1M_METALLIB=
Q1M_PRESENT=
SDL_SPACES=1
arg=run
arg=$root/player dir/sp
arg=rerelease
arg=my-mod
arg=$bundle/Contents/MacOS/ironwail
arg=-fullscreen
arg=-noudp"
  rm -f "$root/my logs/q1-metal-sp.log"
  env -i $env SDL_VIDEO_MAC_FULLSCREEN_SPACES=0 Q1M_SP_FLAVOR=classic Q1M_SP_GAME=id1 "$bundle/Contents/MacOS/launch" >/dev/null 2>&1
  ok "$what single player keeps a caller's SDL_VIDEO_MAC_FULLSCREEN_SPACES" grep -Fxq SDL_SPACES=0 "$root/my logs/q1-metal-sp.log"
  ok "$what single player leaves the QuakeWorld log alone" test ! -e "$root/my logs/q1-metal.log"
}

mkdir -p "$box/no-wine"
for t in wine wineserver; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 98\n' "$box/wine.calls" >"$box/no-wine/$t"
  chmod +x "$box/no-wine/$t"
done
export PATH="$box/no-wine:$PATH"

ok "checkout bundle-conf compiles applauncher" q bundle-conf
app="$q1m/QuakeNative.app"
conf="$app/Contents/Resources/launcher.conf"
qconf="$app/Contents/Resources/launcher-qw.conf"
plist="$app/Contents/Info.plist"
ok "checkout bundle has launch, Info.plist, PkgInfo, launcher.conf" eval '[[ -x "$app/Contents/MacOS/launch" && -f "$plist" && -f "$app/Contents/PkgInfo" && -f "$conf" ]]'
is "checkout Info.plist CFBundleName" "$(pl CFBundleName "$plist")" "Quake Native"
is "checkout Info.plist CFBundleIdentifier is distinct from glmt" "$(pl CFBundleIdentifier "$plist")" "cz.jandrly.quakenative"
is "checkout Info.plist CFBundleExecutable" "$(pl CFBundleExecutable "$plist")" "launch"
if [[ "$(uname -s)" == Darwin && -f "$repo/release/AppIcon.icon/icon.json" ]]; then
  is "checkout Info.plist CFBundleIconFile uses Liquid Glass AppIcon on Darwin" "$(pl CFBundleIconFile "$plist")" "AppIcon"
  is "checkout Info.plist CFBundleIconName uses AppIcon on Darwin" "$(pl CFBundleIconName "$plist")" "AppIcon"
  ok "checkout bundle has compiled Assets.car and AppIcon.icns on Darwin" eval '[[ -f "$app/Contents/Resources/Assets.car" && -f "$app/Contents/Resources/AppIcon.icns" ]]'
else
  is "checkout Info.plist CFBundleIconFile falls back to ezquake.icns off Darwin" "$(pl CFBundleIconFile "$plist")" "ezquake.icns"
fi
is "checkout Info.plist LSApplicationCategoryType" "$(pl LSApplicationCategoryType "$plist")" "public.app-category.action-games"
is "checkout Info.plist LSMinimumSystemVersion (no FirstStart)" "$(pl LSMinimumSystemVersion "$plist")" "15.0"
ok "checkout Info.plist has LSSupportsGameMode, NSHighResolutionCapable, NSDesktopFolderUsageDescription" eval 'grep -q "<key>LSSupportsGameMode</key><true/>" "$plist" && grep -q "<key>NSHighResolutionCapable</key><true/>" "$plist" && [[ "$(pl NSDesktopFolderUsageDescription "$plist")" == "Collect Logs saves its zip file to your Desktop." ]]'
ok "checkout bundle without FirstStart has no window, gate, or hardcoded debug/stats lines" eval '! grep -q -E "^(window|gate|window-if|daily) |^env (APPLAUNCHER_WINDOW|Q1M_STATS|Q1M_DEBUG|MTL_HUD_ENABLED)=" "$conf" "$qconf" && [[ ! -e "$app/Contents/MacOS/FirstStart" ]]'
conf_is "checkout launcher.conf lists qw first and holds only shared lines" "$conf" "profile qw
profile sp
env QOM_GAME_DIR=\${Q1M_DIR:-$q1m}
env QOM_LOGS=$QL_WORK/logs"
conf_is "checkout launcher-qw.conf" "$qconf" "$(sed 's/|Quake has no game data yet[.]$/|The game folder has no id1\/pak0.pak yet. Run scripts\/q1-metal.zsh use free./' "$box/qw.lines")"
conf_is "checkout launcher-sp.conf" "$app/Contents/Resources/launcher-sp.conf" "$(<"$box/sp.lines")"
ok "checkout compiled launch binary has zero build-host paths" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "$app/Contents/MacOS/launch"'
ok "glmt bundle ID collision is refused" eval '! Q1M_BUNDLE_ID=cz.jandrly.quakeonmac.ezquake Q1M_APP="$box/collide.app" q bundle-conf'
ok "glmt pack bundle ID collision is refused" eval '! Q1M_BUNDLE_ID=cz.jandrly.quakeonmac.ezquake.pack Q1M_APP="$box/collide2.app" q bundle-conf'
ok "glmt standalone app bundle ID collision is refused" eval '! Q1M_BUNDLE_ID=cz.jandrly.quakeonmac Q1M_APP="$box/collide3.app" q bundle-conf'
ok "legacy quakeonmac.ezquake.metal ID collision is refused" eval '! Q1M_BUNDLE_ID=cz.jandrly.quakeonmac.ezquake.metal Q1M_APP="$box/collide4.app" q bundle-conf'
install_standin "$app"

start_app() {
  local bundle=$1; shift
  local -a e=() a=()
  while (( $# )) && [[ "$1" != -- ]]; do e+=("$1"); shift; done
  if (( $# )); then shift; a=("$@"); fi
  env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "${e[@]}" "$bundle/Contents/MacOS/launch" "${a[@]}" 2>&1
}

out=$(start_app "$app"); code=$?
ok "missing id1/pak0.pak refuses with alert and does not start game" eval '(( code == 1 )) && has "$out" "no id1/pak0.pak" && [[ ! -s "$QL_WORK/logs/q1-metal.log" ]]'

out=$(start_app "$app" "QOM_LOGS="); code=$?
ok "empty QOM_LOGS handed over refuses naming QOM_LOGS" eval '(( code == 1 )) && has "$out" "(QOM_LOGS)" && [[ ! -e /q1-metal.log ]]'

mkdir -p "$q1m/game/id1"
: >"$q1m/game/id1/pak0.pak"
rm -rf "$QL_WORK/logs"
start_app "$app" >/dev/null
out=$(cat "$QL_WORK/logs/q1-metal.log" 2>/dev/null)
ok "checkout launch: Q1M_PRESENT=async" line "$out" "Q1M_PRESENT=async"
ok "checkout launch: Q1M_ONE_ON_ITS_WAY=1" line "$out" "Q1M_ONE_ON_ITS_WAY=1"
ok "checkout launch: SDL_VIDEO_MAC_FULLSCREEN_SPACES=1" line "$out" "SDL_SPACES=1"
ok "checkout launch: Q1M_METALLIB resolves inside bundle Resources" line "$out" "Q1M_METALLIB=$app/Contents/MacOS/../Resources/q1mtl.metallib"
ok "checkout launch: -basedir is work/q1-metal/game" line "$out" "kv:-basedir=$q1m/game"
ok "checkout launch: HOME is work/q1-metal/home" line "$out" "HOME=$q1m/home"
ok "checkout launch: vid_fullscreen 1 and vid_usedesktopres 1" eval 'line "$out" "kv:vid_fullscreen=1" && line "$out" "kv:vid_usedesktopres=1"'
ok "checkout launch: cl_maxfps 308" line "$out" "kv:cl_maxfps=308"
ok "checkout launch: vid_hwgammacontrol 0" line "$out" "kv:vid_hwgammacontrol=0"
ok "checkout launch: double-click adds +menu_main" line "$out" "arg=+menu_main"

rm -f "$QL_WORK/logs/q1-metal.log"
start_app "$app" "Q1M_FPS=154" -- +map dm6 >/dev/null
out=$(cat "$QL_WORK/logs/q1-metal.log" 2>/dev/null)
ok "runtime Q1M_FPS=154 overrides cl_maxfps" line "$out" "kv:cl_maxfps=154"
ok "caller args appended last and suppress +menu_main" eval 'line "$out" "arg=+map" && line "$out" "arg=dm6" && ! line "$out" "arg=+menu_main"'
ok "checkout launch leaves Q1M_DEBUG, Q1M_STATS, MTL_HUD_ENABLED unset by default" eval 'line "$out" "Q1M_DEBUG=" && line "$out" "Q1M_STATS=" && line "$out" "MTL_HUD_ENABLED="'

rm -f "$QL_WORK/logs/q1-metal.log"
start_app "$app" "Q1M_FPS_IN_ARGS=1" "Q1M_LAUNCH_ARGS=+cl_maxfps 231 +set developer 1" "MTL_HUD_ENABLED=1" "Q1M_DEBUG=1" "Q1M_STATS=250" >/dev/null
out=$(cat "$QL_WORK/logs/q1-metal.log" 2>/dev/null)
ok "Q1M_LAUNCH_ARGS passes cl_maxfps 231 and developer 1" eval 'line "$out" "kv:cl_maxfps=231" && line "$out" "kv:developer=1"'
ok "Q1M_FPS_IN_ARGS suppresses duplicate cl_maxfps" eval '[[ "$(grep -c "^kv:cl_maxfps=" "$QL_WORK/logs/q1-metal.log")" == 1 ]]'
ok "MTL_HUD_ENABLED, Q1M_DEBUG, Q1M_STATS pass through to game" eval 'line "$out" "MTL_HUD_ENABLED=1" && line "$out" "Q1M_DEBUG=1" && line "$out" "Q1M_STATS=250"'

handed="$box/handed over"
mkdir -p "$handed/player dir/game/id1" "$handed/my logs"
: >"$handed/player dir/game/id1/pak0.pak"
start_app "$app" "QOM_GAME_DIR=$handed/player dir" "QOM_LOGS=$handed/my logs" >/dev/null
hout=$(cat "$handed/my logs/q1-metal.log" 2>/dev/null)
ok "handed over QOM_GAME_DIR with spaces wins for -basedir" line "$hout" "kv:-basedir=$handed/player dir/game"
ok "handed over QOM_GAME_DIR wins for HOME" line "$hout" "HOME=$handed/player dir/home"

sp_starts checkout "$app"

if (( portable )); then
nospace_app="$box/nospace/QuakeNative.app"
ok "Q1M_SPACE=0 bundle-conf succeeds" eval 'Q1M_SPACE=0 Q1M_APP="$nospace_app" q bundle-conf'
ok "Q1M_SPACE=0 omits SDL_VIDEO_MAC_FULLSCREEN_SPACES for QuakeWorld" eval '! grep -q "SDL_VIDEO_MAC_FULLSCREEN_SPACES" "$nospace_app"/Contents/Resources/launcher{,-qw}.conf'
conf_is "Q1M_SPACE=0 turns Spaces off for single player" "$nospace_app/Contents/Resources/launcher-sp.conf" "$(sed 's/^env SDL_VIDEO_MAC_FULLSCREEN_SPACES=1$/env SDL_VIDEO_MAC_FULLSCREEN_SPACES=0/' "$box/sp.lines")"

win_app="$box/windowed/QuakeNative.app"
ok "Q1M_WINDOW=1280x720 Q1M_FPS=154 bundle-conf succeeds" eval 'Q1M_WINDOW=1280x720 Q1M_FPS=154 Q1M_APP="$win_app" q bundle-conf'
install_standin "$win_app"
rm -f "$QL_WORK/logs/q1-metal.log"
start_app "$win_app" >/dev/null
wout=$(cat "$QL_WORK/logs/q1-metal.log" 2>/dev/null)
ok "Q1M_WINDOW=1280x720 sets windowed flags" eval 'line "$wout" "kv:vid_fullscreen=0" && line "$wout" "kv:vid_win_width=1280" && line "$wout" "kv:vid_win_height=720"'
ok "Q1M_FPS=154 sets default cl_maxfps 154" line "$wout" "kv:cl_maxfps=154"
is "Q1M_WINDOW=1280x720 opens Ironwail in a window" "$(tail -5 "$win_app/Contents/Resources/launcher-sp.conf")" "arg -window
arg -width
arg 1280
arg -height
arg 720"
ok "invalid Q1M_WINDOW rejected before staging" eval '! Q1M_WINDOW=bad Q1M_APP="$box/badw.app" q bundle-conf && [[ ! -e "$box/badw.app" ]]'
ok "Q1M_FPS=0 uncapped accepted in bundle-conf" eval 'Q1M_FPS=0 Q1M_APP="$box/fps0.app" q bundle-conf'
ok "invalid Q1M_FPS rejected before staging" eval '! Q1M_FPS=abc Q1M_APP="$box/badf.app" q bundle-conf && [[ ! -e "$box/badf.app" ]]'

mkdir "$box/cc bin"
cat >"$box/cc bin/cc" <<'CC'
#!/bin/zsh
[[ "$*" != --version ]] || { print -r -- "$CC_SAYS"; exit 0; }
print -r -- "$*" >>"$CC_LOG"
PATH="${PATH#*:}" exec cc "$@"
CC
chmod +x "$box/cc bin/cc"
export CC_LOG="$box/cc.log"
compiled() {
  : >"$CC_LOG"
  PATH="$box/cc bin:$PATH" CC_SAYS=$1 Q1M_APP="$box/cached.app" q bundle-conf >/dev/null || return 1
  [[ "$(grep -c . "$CC_LOG")" == $2 && -x "$box/cached.app/Contents/MacOS/launch" && -x "$box/cached.app/Contents/Helpers/q1-sp" ]]
}
ok "a new compiler builds launch and q1-sp" compiled one 2
ok "the same sources and compiler reuse launch and q1-sp" compiled one 0
ok "another compiler rebuilds them" compiled two 2
is "only the current launch and q1-sp stay cached" "$(print -rl -- "$q1m"/.cache/(launch|q1-sp)-*(N) | grep -c .)" 2

(
  ROOT="$box/fresh/quake" SHARED="$box/fresh/shared" Q1M_SRC="$box/fresh/src" Q1M_SDL="$box/fresh/sdl" SPARKLE_VERSION=1
  sparkle="$SHARED/.cache/sparkle-1"
  mkdir -p "$ROOT/app/.build" "$SHARED/scripts" "$SHARED/kit/Sources" "$sparkle"
  touch "$ROOT/app/Q1Theme.swift" "$ROOT/app/build.zsh" "$SHARED/scripts/sparkle.zsh" "$SHARED/kit/Sources/Window.swift" "$sparkle/LICENSE"
  touch -t 202001010000 "$ROOT"/app/*(.) "$SHARED"/**/*(.D)
  print 'exit 0' >"$ROOT/app/.build/FirstStart"
  chmod +x "$ROOT/app/.build/FirstStart"
  print -r -- "0 $sparkle" >"$ROOT/app/.build/flavor"
  setopt extendedglob
  eval "$(sed -n '/^firststart_fresh() {$/,/^}$/p' "$here/q1-metal.zsh")"
  unset Q1N_SWIFT6 Q1N_SPARKLE FIRSTSTART_SPARKLE
  firststart_fresh || exit 1
  ! Q1N_SWIFT6=1 firststart_fresh || exit 1
  touch -t 203001010000 "$SHARED/kit/Sources/Window.swift"
  ! firststart_fresh
)
is "the first-start window is rebuilt only for new sources or another Swift mode" $? 0
fi

if [[ $(uname -s) == Darwin ]]; then
  mkdir -p "$box/bin"
  for tool in ezquake mkq1fixture pngcheck; do cp "$box/ezquake.stand-in" "$box/bin/$tool"; done
  touch "$box/bin/q1mtl.metallib"
  direct_play() { Q1M_APP="$box/missing.app" Q1M_BIN="$box/bin" q play; }
  ok "direct play uses private home and no implicit stats" eval '
    direct_play && grep -Fxq "HOME=$q1m/home" "$QL_WORK/logs/q1-metal.log" &&
    grep -Fxq "Q1M_STATS=" "$QL_WORK/logs/q1-metal.log"'
  ok "direct play with debug logging matches the launcher" eval '
    Q1M_DEBUG=1 direct_play && grep -Fxq "arg=-condebug" "$QL_WORK/logs/q1-metal.log" &&
    grep -Fxq "Q1M_STATS=1000" "$QL_WORK/logs/q1-metal.log" &&
    grep -Fxq "Q1M_FLIP_TRACE=$QL_WORK/logs/flip-trace.log" "$QL_WORK/logs/q1-metal.log"'
fi

ship="$box/ship/QuakeNative.app"
ok "shared bundle leaves checkout intact by default" eval 'Q1M_BUNDLE=shared q bundle-conf && [[ -f "$q1m/shared/QuakeNative.app/Contents/Info.plist" ]]'
ok "shared bundle-conf succeeds" eval 'Q1M_BUNDLE=shared Q1M_APP="$ship" q bundle-conf'
sconf="$ship/Contents/Resources/launcher.conf"
splist="$ship/Contents/Info.plist"
if [[ "$(uname -s)" == Darwin && -f "$repo/release/AppIcon.icon/icon.json" ]]; then
  ok "shared bundle uses Liquid Glass AppIcon (Assets.car + AppIcon.icns + CFBundleIconName)" eval '
    [[ "$(pl CFBundleIconFile "$splist")" == "AppIcon" && "$(pl CFBundleIconName "$splist")" == "AppIcon" && -f "$ship/Contents/Resources/Assets.car" && -f "$ship/Contents/Resources/AppIcon.icns" ]]'
fi
ok "shared bundle has zero build-host paths in configs and launch binary" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "${sconf:h}"/launcher*.conf "$splist" "$ship"/Contents/{MacOS/launch,Helpers/q1-sp}'
conf_is "shared launcher.conf resolves to Application Support/Quakes on Mac/games/quake-metal" "$sconf" "profile qw
profile sp
$shared_env"
conf_is "shared launcher-qw.conf" "${sconf:h}/launcher-qw.conf" "$(<"$box/qw.lines")"
conf_is "shared launcher-sp.conf" "${sconf:h}/launcher-sp.conf" "$(<"$box/sp.lines")"
install_standin "$ship"

fake="$box/shared user"
slib="$fake/Library/Application Support/Quakes on Mac/games/quake-metal"
slog="$fake/Library/Logs/Quakes on Mac/q1-metal.log"
out=$(env -i PATH="$PATH" HOME="$fake" APPLAUNCHER_NO_ALERT=1 "$ship/Contents/MacOS/launch" 2>&1); code=$?
ok "shared bundle with no pak0.pak refuses" eval '(( code == 1 )) && has "$out" "Quake has no game data yet."'

mkdir -p "$slib/game/id1"
: >"$slib/game/id1/pak0.pak"
mv "$box/ship" "$box/moved ship"
moved="$box/moved ship/QuakeNative.app"
env -i PATH="$PATH" HOME="$fake" APPLAUNCHER_NO_ALERT=1 "$moved/Contents/MacOS/launch" >/dev/null 2>&1
sout=$(cat "$slog" 2>/dev/null)
ok "relocated shared bundle launches against shared games/quake-metal/game" line "$sout" "kv:-basedir=$slib/game"
ok "relocated shared bundle uses shared games/quake-metal/home" line "$sout" "HOME=$slib/home"
ok "relocated shared bundle tracks moved bundle path" line "$sout" "FOLDER=$moved/Contents/MacOS"
sp_starts "relocated shared" "$moved"

fs="$box/firststart build"
mkdir -p "$fs/Resources/Fonts" "$fs/Resources/Art"
print x >"$fs/Resources/Fonts/BarlowCondensed.ttf"
print x >"$fs/Resources/Art/q1-background.jpg"
print x >"$fs/Resources/Art/q1-logo.png"
print x >"$fs/Resources/Art/q1-steam-logo.png"
print x >"$fs/Resources/Art/q2-steam-logo.png"
print x >"$fs/Resources/Art/ql-steam-logo.png"
cat >"$fs/FirstStart" <<'WINDOW'
#!/bin/zsh
res="${0:A:h}/../Resources"
script="$res/$(sed -n 's/^script=//p' "$res/first-start.conf")"
if [[ "${1:-}" == --check-updates ]]; then
  print -r -- "check: marker=${QOM_UPDATE_AVAILABLE:-} home=$HOME" >>"$WINDOW_SAYS.check"
  if [[ -n "${STANDIN_UPDATE:-}" ]]; then
    mkdir -p "${QOM_UPDATE_AVAILABLE:h}"
    print -r -- "$STANDIN_UPDATE" >"$QOM_UPDATE_AVAILABLE"
  fi
  exit 0
fi
[[ -z "${APPLAUNCHER_WINDOW_IF:-}" ]] || print -r -- "window: for=$APPLAUNCHER_WINDOW_IF" >>"$WINDOW_SAYS.for"
{
  print -r -- "window: game=$(sed -n 's/^game=//p' "$res/first-start.conf") home=$HOME launcher=$APPLAUNCHER_EXECUTABLE"
  print -r -- "window: before ready=$("$script" source | sed -n 's/^ready=//p') dir=$QOM_GAME_DIR"
} >>"$WINDOW_SAYS"
if [[ -n "${STANDIN_PLAY_FREE:-}" ]]; then
  "$script" use free >/dev/null 2>&1 || { print -r -- "window: use free failed" >>"$WINDOW_SAYS"; exit 1; }
  print -r -- "window: after ready=$("$script" source | sed -n 's/^ready=//p') source=$("$script" source | sed -n 's/^source=//p')" >>"$WINDOW_SAYS"
  APPLAUNCHER_PLAY=1 exec "$APPLAUNCHER_EXECUTABLE" "$@"
fi
exit 0
WINDOW
chmod +x "$fs/FirstStart"

ok "bundle-window refuses when Q1M_FIRSTSTART=0 and creates nothing" eval '! Q1M_FIRSTSTART=0 q bundle-window "$box/no-win.app" && [[ ! -e "$box/no-win.app" ]]'
bw="$box/bw-only/QuakeNative.app"
ok "bundle-window stages FirstStart, exact Q1 art pair only, q1-metal.zsh (no q1.zsh)" eval '
  Q1M_FIRSTSTART="$fs" q bundle-window "$bw" &&
  [[ -x "$bw/Contents/MacOS/FirstStart" &&
     -f "$bw/Contents/Resources/Fonts/BarlowCondensed.ttf" &&
     -f "$bw/Contents/Resources/Art/q1-background.jpg" &&
     -f "$bw/Contents/Resources/Art/q1-logo.png" &&
     ! -e "$bw/Contents/Resources/Art/q1-steam-logo.png" &&
     ! -e "$bw/Contents/Resources/Art/q2-steam-logo.png" &&
     ! -e "$bw/Contents/Resources/Art/ql-steam-logo.png" &&
     -f "$bw/Contents/Resources/first-start.conf" &&
     -f "$bw/Contents/Resources/scripts/q1-metal.zsh" &&
     -f "$bw/Contents/Resources/scripts/common.zsh" &&
     -f "$bw/Contents/Resources/scripts/q1-nquake.list" &&
     -x "$bw/Contents/Helpers/q1-sp" &&
     ! -e "$bw/Contents/Resources/scripts/q1.zsh" ]]'
ok "bundled q1-sp has zero build-host paths" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "$bw/Contents/Helpers/q1-sp"'
if [[ "$(uname -s)" == Darwin ]]; then
  is "bundled q1-sp is arm64 for macOS 15.0" "$(lipo -archs "$bw/Contents/Helpers/q1-sp") $(otool -l "$bw/Contents/Helpers/q1-sp" | awk '$1 == "minos" { print $2 }')" "arm64 15.0"
fi
checks=$((checks + 1))
zsh "$repo/tools/test-q1-sp-probe.zsh" "$bw/Contents/Resources/scripts/q1-metal.zsh" "$box/sp probe" || failures=$((failures + 1))
checks=$((checks + 1))
python3 -B "$repo/tools/test-q1-sp-import.py" "$bw/Contents/Resources/scripts/q1-metal.zsh" "$box" || failures=$((failures + 1))
if (( portable )); then
stamp_dir="$box/stamp-root"
mkdir -p "$stamp_dir/app/Resources/Art" "$stamp_dir/scripts" "$stamp_dir/tools"
cp "$repo"/tools/q1-sp*.(c|h) "$stamp_dir/tools/"
cp "$repo"/app/*.swift "$repo/app/build.zsh" "$stamp_dir/app/"
cp "$repo/app/Resources/Art/q1-background.jpg" "$repo/app/Resources/Art/q1-logo.png" "$stamp_dir/app/Resources/Art/"
cp "$here/q1-metal.zsh" "$here/q1-nquake.list" "$stamp_dir/scripts/"
cp -R "$iw" "$stamp_dir/iw"
stamp_fn() {
  zsh -c '
    set -euo pipefail
    ROOT="$1"; SHARED="$2"; Q1M_HERE="$1/scripts"
    Q1M_SRC="$1/missing-src"; Q1M_SDL="$1/missing-sdl"; Q1M_BUILD="$1/missing-build"; Q1M_IW_BUILD="$1/iw"
    Q1M_ENTITLEMENTS="$1/missing.plist"; SPARKLE_VERSION=2.10.0; Q1M_EXE_NAME=ezquake
    Q1M_PACK=0; Q1M_RELEASE=0; Q1M_BUNDLE_ID=cz.jandrly.quakenative; Q1M_BUNDLE_NAME="Quake Native"; Q1M_SIGN_IDENTITY=-
    BUNDLE_PLAYER=player; BUNDLE_NODATA=nodata; BUNDLE_LOGS=logs; BUNDLE_ROOT=root; BUNDLE_DOWNLOADS=downloads; BUNDLE_UPDATES=updates
    if command -v sha256sum >/dev/null 2>&1; then SHA256=(sha256sum); else SHA256=(shasum -a 256); fi
    bundle_defaults() { :; }
    for fn in emit_qw_conf emit_sp_conf emit_launcher_conf bundle_stamp; do
      eval "$(sed -n "/^$fn() {$/,/^}$/p" "$3")"
    done
    [[ -z "${STAMP_CONF:-}" ]] || functions[$STAMP_CONF]+="; print changed"
    bundle_stamp
  ' _ "$stamp_dir" "$shared" "$here/q1-metal.zsh"
}
stamp=$(stamp_fn)
is "bundle_stamp is stable" "$(stamp_fn)" "$stamp"
for f in app/Resources/Art/q1-background.jpg tools/q1-sp-media.c iw/licenses/SDL2-zlib.txt scripts/q1-metal.zsh; do
  print >>"$stamp_dir/$f"
  next=$(stamp_fn)
  ok "bundle_stamp invalidates when $f changes" eval '[[ ${#next} == 64 && "$next" != "$stamp" ]]'
  stamp=$next
done
for fn in emit_qw_conf emit_sp_conf emit_launcher_conf; do
  next=$(STAMP_CONF=$fn stamp_fn)
  ok "bundle_stamp invalidates when $fn changes" eval '[[ ${#next} == 64 && "$next" != "$stamp" ]]'
done
rm "$stamp_dir/iw/licenses/jsmn-MIT.txt"
next=$(stamp_fn)
ok "bundle_stamp invalidates when a notice goes away" eval '[[ ${#next} == 64 && "$next" != "$stamp" ]]'
ok "invalid Q1M_BUNDLE value is refused" eval '! Q1M_BUNDLE=bogus Q1M_APP="$box/bogus.app" q bundle-conf'
fi

pk="$box/pack/QuakeNative.app"
ok "pack bundle-conf succeeds" eval 'Q1M_BUNDLE=pack Q1M_FIRSTSTART="$fs" Q1M_FEED_URL=https://example.invalid/appcast.xml Q1M_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== Q1M_APP="$pk" q bundle-conf'
is "pack bundle has own identifier" "$(pl CFBundleIdentifier "$pk/Contents/Info.plist")" "cz.jandrly.quakenative.pack"
if [[ "$(uname -s)" == Darwin && -f "$repo/release/AppIcon.icon/icon.json" ]]; then
  ok "pack bundle uses Liquid Glass AppIcon on Darwin" eval '[[ "$(pl CFBundleIconFile "$pk/Contents/Info.plist")" == "AppIcon" && -f "$pk/Contents/Resources/Assets.car" ]]'
fi
is "pack bundle asks for macOS 15.0" "$(pl LSMinimumSystemVersion "$pk/Contents/Info.plist")" "15.0"
ok "pack bundle omits FirstStart, Sparkle, scripts, window/gate/daily" eval '
  [[ ! -e "$pk/Contents/MacOS/FirstStart" && ! -e "$pk/Contents/Resources/first-start.conf" && ! -e "$pk/Contents/Resources/scripts" && ! -e "$pk/Contents/Helpers" ]] &&
  ! grep -q -E "^(window|gate|window-if|daily) " "$pk/Contents/Resources/launcher.conf" &&
  ! grep -q "SUFeedURL" "$pk/Contents/Info.plist"'
conf_is "pack launcher.conf stays direct QuakeWorld" "$pk/Contents/Resources/launcher.conf" "$shared_env
$(<"$box/qw.lines")"
ok "pack bundle has no profile configs" eval '[[ -z "$(print -r -- "$pk"/Contents/Resources/launcher-*.conf(N))" ]]'
install_standin "$pk"
mkdir -p "$box/pack player/game/id1"
: >"$box/pack player/game/id1/pak0.pak"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 APPLAUNCHER_PLAY=1 QOM_GAME_DIR="$box/pack player" \
  QOM_LOGS="$box/pack logs" Q1M_SP_FLAVOR=classic Q1M_SP_GAME=id1 "$pk/Contents/MacOS/launch" >/dev/null 2>&1
ok "pack launch goes straight to ezQuake" line "$(cat "$box/pack logs/q1-metal.log" 2>/dev/null)" "kv:-basedir=$box/pack player/game"
ok "pack bundle has zero build-host paths" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "$pk/Contents/Resources/launcher.conf" "$pk/Contents/Info.plist" "$pk/Contents/MacOS/launch"'

fix="$box/nquake fixture"
"$here/test-q1-fixture.zsh" "$fix" >/dev/null

if (( portable )); then
win="$box/with window/QuakeNative.app"
ok "shared bundle with FirstStart" eval 'Q1M_BUNDLE=shared Q1M_FIRSTSTART="$fs" Q1M_APP="$win" q bundle-conf'
wres="$win/Contents/Resources"
is "first-start.conf sets quake-metal game id with q1-metal.zsh" "$(tr '\n' '|' <"$wres/first-start.conf")" "game=quake-metal|script=scripts/q1-metal.zsh|"
ok "bundled scripts match repo" eval 'cmp -s "$here/q1-metal.zsh" "$wres/scripts/q1-metal.zsh" && cmp -s "$shared/scripts/common.zsh" "$wres/scripts/common.zsh" && cmp -s "$here/q1-nquake.list" "$wres/scripts/q1-nquake.list"'
is "with FirstStart, LSMinimumSystemVersion is 15.0" "$(pl LSMinimumSystemVersion "$win/Contents/Info.plist")" "15.0"
conf_is "launcher.conf opens FirstStart and has no gate lines" "$wres/launcher.conf" "profile qw
profile sp
$shared_env
$window_lines"
ok "shared bundle with FirstStart has zero build-host paths" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "$wres"/launcher*.conf "$wres/first-start.conf" "$win/Contents/Info.plist" "$win/Contents/MacOS/launch"'
install_standin "$win"

first_home="$box/first home"
flib="$first_home/Library/Application Support/Quakes on Mac/games/quake-metal"
flog="$first_home/Library/Logs/Quakes on Mac/q1-metal.log"
mkdir -p "$first_home"
wsays="$box/window.says"
: >"$wsays"
wrun() {
  local -a e=() a=()
  while (( $# )) && [[ "$1" != -- ]]; do e+=("$1"); shift; done
  (( $# )) && shift
  a=("$@")
  env -i PATH="$PATH" HOME="$first_home" APPLAUNCHER_NO_ALERT=1 WINDOW_SAYS="$wsays" \
    Q1M_NQUAKE_URL="$fix/files" Q1M_NQUAKE_LIST="$fix/list" "${e[@]}" "$win/Contents/MacOS/launch" "${a[@]}"
}

wrun >/dev/null 2>&1
is "no data: applauncher opened FirstStart with user HOME" "$(sed -n 1p "$wsays")" "window: game=quake-metal home=$first_home launcher=$win/Contents/MacOS/launch"
is "FirstStart ran bundled script: ready=0 in shared quake-metal dir" "$(sed -n 2p "$wsays")" "window: before ready=0 dir=$flib"
ok "no data: stand-in game did not run" eval '! grep -q "^kv:-basedir=" "$flog" 2>/dev/null'

: >"$wsays"
wrun STANDIN_PLAY_FREE=1 -- +connect 198.51.100.7:27500 >/dev/null 2>&1
is "FirstStart use free via bundled script succeeded" "$(sed -n 3p "$wsays")" "window: after ready=1 source=free"
ok "fresh download loads Pro Defaults after the mouse preset on first start only" eval '
  [[ "$(tail -1 "$flib/game/ezquake/configs/preset.cfg")" == "exec quakemetal-pro.cfg" ]] &&
  grep -q "^gl_loadlitfiles .*0" "$flib/game/qw/quakemetal-pro.cfg" &&
  ! grep -q "quakemetal-pro.cfg" "$flib/game/qw/autoexec.cfg"'
fout=$(cat "$flog" 2>/dev/null)
ok "handover: game launched on shared quake-metal/game" line "$fout" "kv:-basedir=$flib/game"
ok "handover: game HOME is shared quake-metal/home" line "$fout" "HOME=$flib/home"
ok "handover: caller args preserved across FirstStart exec" eval 'line "$fout" "arg=+connect" && line "$fout" "arg=198.51.100.7:27500"'
ok "handover: source file and pak0.pak written under shared games/quake-metal" eval '[[ "$(<"$flib/source")" == free && -f "$flib/game/id1/pak0.pak" ]]'

: >"$wsays"
wrun >/dev/null 2>&1
ok "next launch always opens FirstStart (env APPLAUNCHER_WINDOW=1, no gate)" test -s "$wsays"

: >"$wsays"
rm -f "$flog"
wrun APPLAUNCHER_PLAY=1 Q1M_FPS_IN_ARGS=1 "Q1M_LAUNCH_ARGS=+cl_maxfps 231 -condebug" MTL_HUD_ENABLED=1 Q1M_STATS=1000 Q1M_FLIP_TRACE="$box/flip-trace.log" >/dev/null 2>&1
ok "APPLAUNCHER_PLAY=1 hands over straight to ezquake without opening FirstStart" eval '[[ ! -s "$wsays" ]]'
fout=$(cat "$flog" 2>/dev/null)
ok "FirstStart handover controls FPS cap, -condebug, Metal HUD, Q1M_STATS, and Q1M_FLIP_TRACE" eval '
  line "$fout" "kv:cl_maxfps=231" &&
  [[ "$(grep -c "^kv:cl_maxfps=" "$flog")" == 1 ]] &&
  line "$fout" "arg=-condebug" &&
  line "$fout" "MTL_HUD_ENABLED=1" &&
  line "$fout" "Q1M_STATS=1000" &&
  line "$fout" "Q1M_FLIP_TRACE=$box/flip-trace.log"'

mkdir -p "$win/Contents/Frameworks/Sparkle.framework"
ok "re-running bundle-conf with Q1M_FIRSTSTART=0 removes FirstStart and Frameworks, keeps q1-sp" eval 'Q1M_BUNDLE=shared Q1M_FIRSTSTART=0 Q1M_APP="$win" q bundle-conf && [[ ! -e "$win/Contents/MacOS/FirstStart" && ! -e "$win/Contents/Frameworks" && -x "$win/Contents/Helpers/q1-sp" && ! -e "$wres/first-start.conf" && ! -e "$wres/scripts" ]] && ! grep -q "^window " "$wres/launcher.conf"'
ok "re-running bundle-conf as pack removes q1-sp and the profile configs" eval 'Q1M_BUNDLE=pack Q1M_APP="$win" q bundle-conf && [[ ! -e "$win/Contents/Helpers" && -z "$(print -r -- "$wres"/launcher-*.conf(N))" ]]'

A="$box/the app/Quake Native.app"
ac="$A/Contents"
appq() { env Q1M_BUNDLE=app Q1M_FIRSTSTART="$fs" "$@" "$here/q1-metal.zsh" bundle-conf 2>&1; }
ok "standalone app bundle with Sparkle feed" appq Q1M_APP="$A" Q1M_APP_VERSION=0.2.0 \
  Q1M_FEED_URL=https://example.invalid/releases/latest/download/appcast.xml \
  Q1M_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA==
is "app CFBundleName" "$(pl CFBundleName "$ac/Info.plist")" "Quake Native"
is "app CFBundleIdentifier" "$(pl CFBundleIdentifier "$ac/Info.plist")" "cz.jandrly.quakenative"
is "app version in both Info.plist keys" "$(pl CFBundleShortVersionString "$ac/Info.plist") $(pl CFBundleVersion "$ac/Info.plist")" "0.2.0 0.2.0"
is "app Sparkle SUFeedURL and SUPublicEDKey" "$(pl SUFeedURL "$ac/Info.plist") $(pl SUPublicEDKey "$ac/Info.plist")" "https://example.invalid/releases/latest/download/appcast.xml AAAAC3NzaC1lZDI1NTE5AAAAIA=="
is "app LSMinimumSystemVersion" "$(pl LSMinimumSystemVersion "$ac/Info.plist")" "15.0"
ok "app copyright mentions q1mtl and not glmt" eval 'grep -q "q1mtl" "$ac/Info.plist" && ! grep -q "glmt" "$ac/Info.plist"'
ok "app Sparkle automatic checks/installs false, verification true" eval '
  grep -q "<key>SUEnableAutomaticChecks</key><false/>" "$ac/Info.plist" &&
  grep -q "<key>SUVerifyUpdateBeforeExtraction</key><true/>" "$ac/Info.plist" &&
  grep -q "<key>SUAllowsAutomaticUpdates</key><false/>" "$ac/Info.plist" &&
  grep -q "<key>SUAutomaticallyUpdate</key><false/>" "$ac/Info.plist"'
conf_is "app launcher.conf adds the update lines to the window" "$ac/Resources/launcher.conf" "profile qw
profile sp
$shared_env
$window_lines
$update_lines"
conf_is "app launcher-qw.conf runs the daily check first" "$ac/Resources/launcher-qw.conf" "$(<"$box/qw.lines")
$before_line"
conf_is "app launcher-sp.conf runs the daily check first" "$ac/Resources/launcher-sp.conf" "$(<"$box/sp.lines")
$before_line"
ok "app bundle has zero build-host paths" eval '! LC_ALL=C grep -a -F -e "$box" -e "$repo" -e "$HOME" -e "/Users/" -e "/home/runner" "$ac"/Resources/launcher*.conf "$ac/Resources/first-start.conf" "$ac/Info.plist" "$ac/MacOS/launch"'
ok "app rejects invalid Q1M_APP_VERSION" eval '! appq Q1M_APP="$box/bad/Bad.app" Q1M_APP_VERSION=notaversion'
ok "app rejects feed without public key" eval '! appq Q1M_APP="$box/bad/Bad.app" Q1M_FEED_URL=https://example.invalid/appcast.xml'
ok "app rejects non-https feed URL" eval '! appq Q1M_APP="$box/bad/Bad.app" Q1M_FEED_URL=http://example.invalid/appcast.xml Q1M_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA=='
ok "feed without FirstStart is refused" eval '! Q1M_BUNDLE=shared Q1M_FIRSTSTART=0 Q1M_APP="$box/bad/NoFS.app" Q1M_FEED_URL=https://example.invalid/appcast.xml Q1M_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== q bundle-conf'
ok "app without feed omits Sparkle keys and daily/window-if" eval 'appq Q1M_APP="$box/nofeed/QM.app" && ! grep -q "SUFeedURL" "$box/nofeed/QM.app/Contents/Info.plist" && ! grep -q -E "^(window-if|daily) " "$box/nofeed/QM.app/Contents/Resources/launcher.conf"'
ok "app default destination is work/q1-metal/dist/Quake Native.app" eval 'appq && [[ -f "$q1m/dist/Quake Native.app/Contents/Info.plist" ]]'
rm -rf "$q1m/dist"

install_standin "$A"
upd="$first_home/Library/Caches/Quakes on Mac/updates"
rm -rf "$upd" "$wsays" "$wsays.check" "$wsays.for"
arun() { env -i PATH="$PATH" HOME="$first_home" APPLAUNCHER_NO_ALERT=1 WINDOW_SAYS="$wsays" "$@" "$ac/MacOS/launch" >/dev/null 2>&1; }
arun APPLAUNCHER_PLAY=1 APPLAUNCHER_DAILY_NOW=1 STANDIN_UPDATE=0.3.0
for i in {1..40}; do [[ -f "$upd/quake-metal.available" ]] && break; sleep 0.1; done
ok "daily check via before hook writes stamp and update marker" eval '[[ -f "$upd/quake-metal.checked" && "$(<"$upd/quake-metal.available")" == "0.3.0" ]]'
is "daily check ran with user HOME and marker path" "$(tail -1 "$wsays.check" 2>/dev/null)" "check: marker=$upd/quake-metal.available home=$first_home"
: >"$wsays"
arun APPLAUNCHER_NO_DAILY=1
is "next start with update marker brings FirstStart once for update" "$(tail -1 "$wsays.for" 2>/dev/null)" "window: for=$upd/quake-metal.available"
ok "applauncher unlinked update marker so offer shows once" test ! -e "$upd/quake-metal.available"
: >"$wsays"
arun APPLAUNCHER_PLAY=1 APPLAUNCHER_NO_DAILY=1
ok "handover start after offer goes straight to game" eval '[[ ! -s "$wsays" ]]'

sp_starts app "$A"
if [[ ! -x "$iw_real/ironwail" && -z "${CI:-}" ]]; then
  print "skip launch: no Ironwail: run scripts/iw-metal.zsh build"
else
  real="$box/real app/Quake Native.app"
  checks=$((checks + 1))
  appq Q1M_APP="$real" Q1M_FEED_URL=https://example.invalid/appcast.xml Q1M_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== >/dev/null &&
    cp "$iw_real/ironwail" "$real/Contents/MacOS/" && { [[ "$(uname -s)" != Darwin ]] || cp "$iw_real/iwmtl.metallib" "$real/Contents/Resources/"; } &&
    python3 -B "$repo/tools/test-q1-launch.py" "$real" || failures=$((failures + 1))
fi
fi

snap_dir() { ( cd "$1" && find . -type f | LC_ALL=C sort | while IFS= read -r f; do print -r -- "$f"; cksum <"$f"; done ); }

rm -rf "$q1m/game" "$q1m/source" "$q1m/state" "$q1m/data"
q1_seed="$QL_WORK/q1/nquake"
mkdir -p "$q1_seed/id1" "$q1_seed/qw" "$q1_seed/ezquake/configs"
print -r -- "PACK seeded pak0" >"$q1_seed/id1/pak0.pak"
print -r -- "gpl maps" >"$q1_seed/id1/gpl_maps.pk3"
print -r -- "// seeded autoexec" >"$q1_seed/qw/autoexec.cfg"
print -r -- 'sensitivity "3.0"' >"$q1_seed/ezquake/configs/config.cfg"
printf 'hud_health_scale "1"\r\nname "private"\r\nhud_health_show "1"; bind e "test"\r\n' >"$q1_seed/qw/nquake_default.cfg"
q1_before=$(snap_dir "$QL_WORK/q1")

mkdir -p "$box/no-runtimes"
for t in git python3 python perl shasum; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/runtime.calls" >"$box/no-runtimes/$t"
  chmod +x "$box/no-runtimes/$t"
done
q_no_rt() { PATH="$box/no-runtimes:$PATH" "$here/q1-metal.zsh" "$@" 2>&1; }

ok "use free seeds work/q1-metal/game read-only from work/q1/nquake (no network, no perl/python)" eval 'Q1M_NQUAKE_URL="https://127.0.0.1:9/unreachable" q_no_rt use free'
ok "fresh seed installs KTX shortcuts and online sources without changing the source config" eval '
  grep -qxF "exec quakemetal-pro.cfg" "$q1m/game/qw/autoexec.cfg" &&
  grep -q "^hud_health_scale " "$q1m/game/qw/quakemetal-pro.cfg" &&
  ! grep -Eq "private|bind e" "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -q "^alias addbot " "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -q "^sb_sourcemark .*Europe" "$q1m/game/qw/quakemetal-pro.cfg" &&
  [[ "$(snap_dir "$QL_WORK/q1")" == "$q1_before" ]]'
is "seeded source=free" "$(q_no_rt source | sed -n 's/^source=//p')" "free"
is "seeded ready=1" "$(q_no_rt source | sed -n 's/^ready=//p')" "1"
is "seeded data_kind=free" "$(q_no_rt source | sed -n 's/^data_kind=//p')" "free"
is "seeded data is work/q1-metal/game" "$(q_no_rt source | sed -n 's/^data=//p')" "$q1m/game"
ok "seeded pak0.pak matches work/q1/nquake" cmp -s "$q1_seed/id1/pak0.pak" "$q1m/game/id1/pak0.pak"
is "work/q1/ remained 100% untouched after seeding" "$(snap_dir "$QL_WORK/q1")" "$q1_before"

cd1="$box/a cd"; mkdir -p "$cd1/ID1"; pak "$cd1/ID1/PAK1.PAK" maps/e2m1.bsp maps/e4m8.bsp
flat="$box/flat"; mkdir -p "$flat"; pak "$flat/pak1.pak" maps/e2m1.bsp
other="$box/other pak"; mkdir -p "$other"; pak "$other/pak1.pak" maps/dm9.bsp
empty="$box/empty folder"; mkdir -p "$empty"

state_before=$(snap_dir "$q1m")
out=$(q_no_rt check folder "$cd1"); code=$?
ok "check folder CD layout (ID1/PAK1.PAK) is ok" eval '(( code == 0 )) && line "$out" "folder=$cd1" && line "$out" "folder_state=ok" && line "$out" "folder_message=pak1.pak found."'
is "check folder emits exactly 3 lines" "$(print -r -- "$out" | wc -l | tr -d ' ')" "3"
ok "check folder flat pak1.pak is ok" line "$(q_no_rt check folder "$flat")" "folder_state=ok"
ok "check folder empty dir is missing" line "$(q_no_rt check folder "$empty")" "folder_state=missing"
ok "check folder wrong pak1.pak is missing" line "$(q_no_rt check folder "$other")" "folder_message=That pak1.pak is not the full game's."
is "check folder wrote nothing into work/q1-metal" "$(snap_dir "$q1m")" "$state_before"

ok "use folder rejects wrong pak1.pak and keeps previous free choice" eval '! q_no_rt use folder "$other" && [[ "$(q_no_rt source | sed -n s/^source=//p)" == free ]]'
ok "use folder accepts valid CD layout" q_no_rt use folder "$cd1"
is "after use folder: source=folder ready=1 kind=full" "$(q_no_rt source | sed -n 's/^source=//p'):$(q_no_rt source | sed -n 's/^ready=//p'):$(q_no_rt source | sed -n 's/^data_kind=//p')" "folder:1:full"
ok "after use folder: gpl_maps.pk3 put aside in without-pak1" eval '[[ -f "$q1m/game/id1/pak1.pak" && ! -e "$q1m/game/id1/gpl_maps.pk3" && -f "$q1m/game/id1/without-pak1/gpl_maps.pk3" ]]'
is "work/q1/ still 100% untouched after use folder" "$(snap_dir "$QL_WORK/q1")" "$q1_before"

ok "use free after use folder restores gpl_maps.pk3 and keeps pak1.pak" eval 'q_no_rt use free && [[ -f "$q1m/data/pak1.pak" && ! -e "$q1m/game/id1/pak1.pak" && -f "$q1m/game/id1/gpl_maps.pk3" ]]'

own_manifest="$QL_WORK/bottle/drive_c/Program Files (x86)/Steam/steamapps/appmanifest_2310.acf"
is "without Steam's Quake: steam=absent" "$(q_no_rt source | sed -n 's/^steam=//p')" absent
mkdir -p "${own_manifest:h}"
printf '"AppState"\n{\n\t"StateFlags"\t\t"1026"\n}\n' >"$own_manifest"
is "a Steam download that has no pak yet: steam=installing" "$(q_no_rt source | sed -n 's/^steam=//p')" installing
rm -f "$own_manifest"

xo_bottle="$HOME/Library/Application Support/CrossOver/Bottles/QuakeSteam"
xo_q1="$xo_bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake"
xo_manifest="$xo_bottle/drive_c/Program Files (x86)/Steam/steamapps/appmanifest_2310.acf"
mkdir -p "$xo_q1/Id1"
pak "$xo_q1/Id1/PAK1.PAK" maps/e2m1.bsp
printf '"AppState"\n{\n\t"appid"\t\t"2310"\n\t"StateFlags"\t\t"1026"\n}\n' >"$xo_manifest"
ok "Steam bottle mid-download (StateFlags=1026) is not reported found" eval '[[ "$(q_no_rt source | sed -n s/^steam=//p)" != found ]]'

printf '"AppState"\n{\n\t"appid"\t\t"2310"\n\t"StateFlags"\t\t"4"\n}\n' >"$xo_manifest"
is "Steam bottle (StateFlags=4) detected read-only" "$(q_no_rt source | sed -n 's/^steam=//p')" "found"
is "Steam bottle steam_dir" "$(q_no_rt source | sed -n 's/^steam_dir=//p')" "$xo_q1"
ok "use steam installs pak1.pak from bottle without invoking Wine" q_no_rt use steam
is "after use steam: source=steam ready=1 kind=full" "$(q_no_rt source | sed -n 's/^source=//p'):$(q_no_rt source | sed -n 's/^ready=//p'):$(q_no_rt source | sed -n 's/^data_kind=//p')" "steam:1:full"

ok "use none clears source file and keeps game files" eval 'q_no_rt use none && [[ ! -e "$q1m/source" && -f "$q1m/game/id1/pak0.pak" ]]'

depot_ab="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2310/depot_2311"
depot_flat="$HOME/Library/Application Support/Steam/steamapps/content/app_2310/depot_2311"
is "absent depot reports depot_state=absent and depot_paks=0" "$(q_no_rt source | sed -n 's/^depot_state=//p'):$(q_no_rt source | sed -n 's/^depot_paks=//p')" "absent:0"
ok "steam_app reports valid state" eval '[[ "$(q_no_rt source | sed -n s/^steam_app=//p)" == (running|stopped|absent) ]]'

depot_bad="$box/depot bad"
mkdir -p "$depot_bad/Id1"
pak "$depot_bad/Id1/PAK0.PAK" maps/start.bsp
printf 'NOPE\x0c\x00\x00\x00\x40\x00\x00\x00' >"$depot_bad/Id1/PAK1.PAK"
is "bad PACK magic reports depot_state=invalid and depot_paks=1" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p'):$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_paks=//p')" "invalid:1"
ok "bad PACK magic sets depot_message and refuses use depot" eval '[[ -n "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n s/^depot_message=//p)" ]] && ! Q1M_DEPOT_DIR="$depot_bad" q_no_rt use depot'

pak "$depot_bad/Id1/PAK1.PAK" maps/e2m1.bsp
python3 -c 'import sys; d=open(sys.argv[1],"rb").read(); open(sys.argv[1],"wb").write(d[:-1])' "$depot_bad/Id1/PAK1.PAK"
is "truncated PACK file reports depot_state=invalid" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p')" "invalid"
ok "truncated PACK file refuses use depot" eval '! Q1M_DEPOT_DIR="$depot_bad" q_no_rt use depot'

python3 -c 'import struct,sys; open(sys.argv[1],"wb").write(b"PACK"+struct.pack("<II",12,65)+b"x"*65)' "$depot_bad/Id1/PAK1.PAK"
is "unaligned PACK dir_size (% 64 != 0) reports depot_state=invalid" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p')" "invalid"

python3 -c 'import struct,sys; open(sys.argv[1],"wb").write(b"PACK"+struct.pack("<II",12,0)+b"x"*64)' "$depot_bad/Id1/PAK1.PAK"
is "zero PACK dir_size reports depot_state=invalid" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p')" "invalid"

pak "$depot_bad/Id1/PAK1.PAK" maps/dm9.bsp
is "wrong pak1.pak without maps/e2m1.bsp reports depot_state=invalid" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p')" "invalid"
ok "wrong pak1.pak refuses use depot" eval '! Q1M_DEPOT_DIR="$depot_bad" q_no_rt use depot'

rm -f "$depot_bad/Id1/PAK1.PAK"
is "only pak0.pak present reports depot_state=downloading and depot_paks=1" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p'):$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_paks=//p')" "downloading:1"

pak "$depot_bad/Id1/PAK1.PAK" maps/e2m1.bsp
for ext in tmp download downloading part; do
  : >"$depot_bad/Id1/PAK1.PAK.$ext"
  is "depot with .$ext temp file reports depot_state=downloading" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p')" "downloading"
  ok "depot with .$ext temp file refuses use depot" eval '! Q1M_DEPOT_DIR="$depot_bad" q_no_rt use depot'
  rm -f "$depot_bad/Id1/PAK1.PAK.$ext"
done
is "clean case-insensitive Id1/PAK0.PAK+PAK1.PAK reports depot_state=found and depot_paks=2" "$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_state=//p'):$(Q1M_DEPOT_DIR="$depot_bad" q_no_rt source | sed -n 's/^depot_paks=//p')" "found:2"

depot_rr="$box/depot rerelease"
mkdir -p "$depot_rr/rerelease/id1"
pak "$depot_rr/rerelease/id1/pak0.pak" maps/start.bsp
pak "$depot_rr/rerelease/id1/pak1.pak" maps/e2m1.bsp
is "rerelease/id1 layout reports depot_state=found" "$(Q1M_DEPOT_DIR="$depot_rr" q_no_rt source | sed -n 's/^depot_state=//p')" "found"

depot_root="$box/depot root"
mkdir -p "$depot_root"
pak "$depot_root/pak0.pak" maps/start.bsp
pak "$depot_root/pak1.pak" maps/e2m1.bsp
is "root pak0.pak+pak1.pak layout reports depot_state=found" "$(Q1M_DEPOT_DIR="$depot_root" q_no_rt source | sed -n 's/^depot_state=//p')" "found"

mkdir -p "$depot_flat/Id1"
pak "$depot_flat/Id1/pak0.pak" maps/start.bsp
pak "$depot_flat/Id1/pak1.pak" maps/e2m1.bsp
is "auto-resolved flat Steam depot 2310/2311 reports found and depot_dir" "$(q_no_rt source | sed -n 's/^depot_state=//p')|$(q_no_rt source | sed -n 's/^depot_dir=//p')" "found|$depot_flat"

mkdir -p "$depot_ab/Id1"
pak "$depot_ab/Id1/PAK0.PAK" maps/start.bsp
pak "$depot_ab/Id1/PAK1.PAK" maps/e2m1.bsp
touch -t 202601010000 "$depot_flat/Id1/pak0.pak" "$depot_flat/Id1/pak1.pak"
touch -t 202601020000 "$depot_ab/Id1/PAK0.PAK" "$depot_ab/Id1/PAK1.PAK"
is "newer Steam.AppBundle depot 2310/2311 wins over older flat depot" "$(q_no_rt source | sed -n 's/^depot_dir=//p')" "$depot_ab"
is "Q1M_DEPOT_DIR override isolates from HOME depots" "$(Q1M_DEPOT_DIR="$box/no-such-depot" q_no_rt source | sed -n 's/^depot_state=//p')" "absent"

q_no_rt use free >/dev/null
printf 'bind e "+forward"\nbind mouse1 "+attack"\n' >"$q1m/game/qw/config.cfg"
printf 'gpl maps payload\n' >"$q1m/game/id1/gpl_maps.pk3"
rm -f "$q1m/game/id1/without-pak1/gpl_maps.pk3"
depot_out=$(q_no_rt use depot)
ok "use depot succeeds, emits byte progress, copies pak0+pak1, puts aside gpl_maps.pk3, preserves qw/config.cfg" eval '
  has "$depot_out" "progress=0/" &&
  cmp -s "$depot_ab/Id1/PAK0.PAK" "$q1m/game/id1/pak0.pak" &&
  cmp -s "$depot_ab/Id1/PAK1.PAK" "$q1m/game/id1/pak1.pak" &&
  [[ ! -e "$q1m/game/id1/gpl_maps.pk3" && -f "$q1m/game/id1/without-pak1/gpl_maps.pk3" ]] &&
  grep -qF "bind e \"+forward\"" "$q1m/game/qw/config.cfg"'
is "after use depot: source=depot ready=1 data_kind=full" "$(q_no_rt source | sed -n 's/^source=//p'):$(q_no_rt source | sed -n 's/^ready=//p'):$(q_no_rt source | sed -n 's/^data_kind=//p')" "depot:1:full"
ok "after use depot: source.conf and source compatibility file both record depot" eval '
  grep -qxF "source=depot" "$q1m/source.conf" &&
  [[ "$(<"$q1m/source")" == "depot" ]]'
ok "use depot with explicit dir imports from rerelease/id1" eval '
  q_no_rt use depot "$depot_rr" >/dev/null &&
  cmp -s "$depot_rr/rerelease/id1/pak0.pak" "$q1m/game/id1/pak0.pak" &&
  cmp -s "$depot_rr/rerelease/id1/pak1.pak" "$q1m/game/id1/pak1.pak"'
ok "use free after use depot restores gpl_maps.pk3 cleanly" eval '
  q_no_rt use free >/dev/null &&
  [[ ! -e "$q1m/game/id1/pak1.pak" && -f "$q1m/game/id1/gpl_maps.pk3" && "$(<"$q1m/source")" == "free" ]]'
ok "fresh depot installs pinned defaults and both paks even with an incomplete legacy seed" eval '
  rm -rf "$q1m/game" "$q1m/source" "$q1m/source.conf" &&
  Q1M_NQUAKE_URL="$fix/files" Q1M_NQUAKE_LIST="$fix/list" q_no_rt use depot >/dev/null &&
  grep -qx "exec quakemetal-pro.cfg" "$q1m/game/ezquake/configs/preset.cfg" &&
  grep -q "^sb_sourcemark " "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -q "^alias addbot " "$q1m/game/qw/quakemetal-pro.cfg" &&
  cmp -s "$depot_ab/Id1/PAK0.PAK" "$q1m/game/id1/pak0.pak" &&
  cmp -s "$depot_ab/Id1/PAK1.PAK" "$q1m/game/id1/pak1.pak" &&
  [[ -f "$q1m/game/qw/autoexec.cfg" && ! -e "$q1m/game/id1/gpl_maps.pk3" && -f "$q1m/game/id1/without-pak1/gpl_maps.pk3" ]] &&
  [[ "$(q_no_rt source | sed -n s/^ready=//p):$(q_no_rt source | sed -n s/^source=//p)" == "1:depot" ]]'

is "default prefs in source" "$(q_no_rt source | sed -n 's/^pref_fps=//p'):$(q_no_rt source | sed -n 's/^pref_metal_hud=//p'):$(q_no_rt source | sed -n 's/^pref_skip_launcher=//p'):$(q_no_rt source | sed -n 's/^pref_debug_logging=//p')" "308:0:0:0"
for old new in 125 154 250 231 500 308; do
  print -r -- "fps=$old" >"$q1m/prefs.conf"
  is "saved fps=$old migrates on read" "$(q_no_rt pref fps)" "$new"
  ok "pref rejects legacy fps=$old on write" eval '! q_no_rt pref fps "$old"'
done
ok "pref sets fps=308, metal_hud=1, skip_launcher=1, debug_logging=1" eval '
  q_no_rt pref fps 308 &&
  q_no_rt pref metal_hud 1 &&
  q_no_rt pref skip_launcher 1 &&
  q_no_rt pref debug_logging 1'
is "saved prefs reflected in source and prefs.conf" "$(q_no_rt source | sed -n 's/^pref_fps=//p'):$(q_no_rt source | sed -n 's/^pref_metal_hud=//p'):$(q_no_rt source | sed -n 's/^pref_skip_launcher=//p'):$(q_no_rt source | sed -n 's/^pref_debug_logging=//p')" "308:1:1:1"
ok "prefs.conf persists all 4 keys" eval '
  grep -qxF "fps=308" "$q1m/prefs.conf" &&
  grep -qxF "metal_hud=1" "$q1m/prefs.conf" &&
  grep -qxF "skip_launcher=1" "$q1m/prefs.conf" &&
  grep -qxF "debug_logging=1" "$q1m/prefs.conf"'
is "the game to start is QuakeWorld until another one is saved" "$(q_no_rt pref game):$(q_no_rt source | sed -n 's/^pref_game=//p')" "qw:qw"
for game in "rerelease/my mod" classic/hipnotic qw; do
  ok "pref saves game=$game with the other launch options" q_no_rt prefs set "game=$game" skip_launcher=1
  is "saved game=$game reflected in source" "$(q_no_rt source | sed -n 's/^pref_game=//p')" "$game"
done
for game in "" id1 remaster/id1 rerelease/ $'rerelease/a\nfps=0'; do
  ok "pref rejects game=${(q)game}" eval '! q_no_rt pref set "game=$game" && [[ "$(q_no_rt pref game):$(q_no_rt pref fps)" == qw:308 ]]'
done
print -r -- "game=remaster/id1" >>"$q1m/prefs.conf"
is "an unknown saved game falls back to QuakeWorld" "$(q_no_rt pref game)" "qw"
q_no_rt pref game qw >/dev/null
ok "prefs set batch syntax accepts fps=0 and metal_hud=0" eval '
  q_no_rt prefs set fps=0 metal_hud=0 &&
  [[ "$(q_no_rt pref fps)" == "0" && "$(q_no_rt pref metal_hud)" == "0" ]]'
ok "pref accepts fps=154 and fps=231" eval '
  q_no_rt pref fps 154 && [[ "$(q_no_rt pref fps)" == "154" ]] &&
  q_no_rt pref fps 231 && [[ "$(q_no_rt pref fps)" == "231" ]]'
ok "pref rejects invalid key and invalid values without clobbering prefs.conf" eval '
  ! q_no_rt pref bogus 1 &&
  ! q_no_rt pref fps 999 &&
  ! q_no_rt pref metal_hud 2 &&
  ! q_no_rt pref skip_launcher yes &&
  ! q_no_rt pref debug_logging -1 &&
  [[ "$(q_no_rt pref fps)" == "231" && "$(q_no_rt pref skip_launcher)" == "1" ]]'

rm -rf "$q1m/game/ezquake/configs"
is "config discovery: home_config_present=no when ezquake/configs has no cfg" "$(q_no_rt source | sed -n 's/^home_config_present=//p')" "no"
is "config discovery: home_config_dir is Q1M_GAME/ezquake/configs" "$(q_no_rt source | sed -n 's/^home_config_dir=//p')" "$q1m/game/ezquake/configs"
is "config discovery: detects work/q1/nquake/ezquake/configs read-only" "$(q_no_rt source | sed -n 's/^detected_config_dir=//p')|$(q_no_rt source | sed -n 's/^detected_config_count=//p')" "$q1_seed/ezquake/configs|1"

mkdir -p "$q1m/game/qw"
cat >"$q1m/game/qw/autoexec.cfg" <<'CFG'
bind e "+forward"
bind d "+back"
bind mouse1 "+attack"
bind q "impulse 7"
CFG
print -r -- 'gl_loadlitfiles "1"' >"$q1m/game/qw/quakemetal-pro.cfg"
is "before pro-defaults: pro_defaults_applied is empty" "$(q_no_rt source | sed -n 's/^pro_defaults_applied=//p')" ""
ok "pro-defaults writes all verified ezQuake 3.6.9 competitive cvars, hooks autoexec.cfg, and preserves personal binds/settings" eval '
  q_no_rt pro-defaults &&
  grep -q "^gl_loadlitfiles .*0" "$q1m/game/qw/quakemetal-pro.cfg" &&
  [[ -f "$q1m/game/qw/quakemetal-pro.cfg" && -f "$q1m/game/qw/autoexec.cfg.bak" ]] &&
  grep -qxF '\''ruleset "smackdown"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_independentPhysics "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_physfps "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_physfps_spectator "77"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_earlypackets "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_c2spps "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_nolerp "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_nopred "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_fakeshaft "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_fakeshaft_extra_updates "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_pext "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_pext_floatcoords "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_pext_256packetentities "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_pext_chunkeddownloads "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_pext_limits "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''rate "50000"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''r_fullbrightSkins "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''r_skincolormode "5"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''r_enemyskincolor "0 255 0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''noskins "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_deadbodyFilter "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_gibFilter "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''cl_muzzleflash "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''fov "110"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''default_fov "110"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''scr_zoomfov "75"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''scr_zoomsensitivity "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''in_raw "1"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''m_yaw "0.022"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''m_pitch "0.022"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''m_accel "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''m_filter "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''r_dynamic "2"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''vid_hwgammacontrol "0"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''gl_texturemode "GL_LINEAR_MIPMAP_LINEAR"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''gl_anisotropy "16"'\'' "$q1m/game/qw/quakemetal-pro.cfg" &&
  ! grep -qE "^(bind|sensitivity|name|topcolor|bottomcolor|skin|team|setinfo|cl_fakename)[[:space:]]" "$q1m/game/qw/quakemetal-pro.cfg" &&
  grep -qxF '\''exec quakemetal-pro.cfg'\'' "$q1m/game/qw/autoexec.cfg" &&
  grep -qxF '\''bind e "+forward"'\'' "$q1m/game/qw/autoexec.cfg" &&
  grep -qxF '\''bind q "impulse 7"'\'' "$q1m/game/qw/autoexec.cfg"'
ok "pro-defaults is idempotent (no duplicate exec line)" eval '
  q_no_rt pro-defaults >/dev/null &&
  [[ "$(grep -c -F "exec quakemetal-pro.cfg" "$q1m/game/qw/autoexec.cfg")" == 1 ]]'
is "after pro-defaults: pro_defaults_applied=1" "$(q_no_rt source | sed -n 's/^pro_defaults_applied=//p')" "1"

ext_cfg="$box/old ezquake"
mkdir -p "$ext_cfg/ezquake/configs" "$q1m/game/ezquake/configs"
printf 'name "FragMaster"\nbind f "+moveup"\nsensitivity "2.75"\n' >"$ext_cfg/ezquake/configs/config.cfg"
printf 'echo imported-extra\n' >"$ext_cfg/ezquake/configs/hud.cfg"
printf 'old-local-config\n' >"$q1m/game/ezquake/configs/config.cfg"
ok "import-config copies into ezquake/configs, preserves original .bak and qw/autoexec.cfg hook, records imported_config_from" eval '
  q_no_rt import-config "$ext_cfg" &&
  grep -qxF "old-local-config" "$q1m/game/ezquake/configs/config.cfg.bak" &&
  grep -qxF '\''sensitivity "2.75"'\'' "$q1m/game/ezquake/configs/config.cfg" &&
  grep -qxF "echo imported-extra" "$q1m/game/ezquake/configs/hud.cfg" &&
  grep -qxF '\''exec quakemetal-pro.cfg'\'' "$q1m/game/qw/autoexec.cfg"'
ok "second import-config preserves original config.cfg.bak" eval '
  printf '\''sensitivity "4.0"\n'\'' >"$ext_cfg/ezquake/configs/config.cfg" &&
  q_no_rt import-config "$ext_cfg" >/dev/null &&
  grep -qxF "old-local-config" "$q1m/game/ezquake/configs/config.cfg.bak" &&
  grep -qxF '\''sensitivity "4.0"'\'' "$q1m/game/ezquake/configs/config.cfg"'
printf 'name "FragMaster"\nbind f "+moveup"\nsensitivity "2.75"\n' >"$q1m/game/ezquake/configs/config.cfg"
is "after import-config: home_config_present=yes and imported_config_from recorded" "$(q_no_rt source | sed -n 's/^home_config_present=//p')|$(q_no_rt source | sed -n 's/^imported_config_from=//p')" "yes|$ext_cfg/ezquake/configs"
is "work/q1/ remained untouched through config discovery and import" "$(snap_dir "$QL_WORK/q1")" "$q1_before"

opened_log="$box/opened.log"
printf '#!/bin/sh\necho "$1" >"%s"\n' "$opened_log" >"$box/fake-open"
chmod +x "$box/fake-open"
ok "open-config opens and prints Q1M_GAME/ezquake/configs" eval '
  out=$(Q1M_OPEN="$box/fake-open" q_no_rt open-config) &&
  [[ "$out" == "$q1m/game/ezquake/configs" && "$(<"$opened_log")" == "$q1m/game/ezquake/configs" ]]'

mkdir -p "$QL_WORK/logs" "$q1m/bin"
cat >"$QL_WORK/logs/q1-metal.log" <<EOF
q1mtl: init complete backend=metal version 1.2.3.4
vsync: Failed to disable vsync on display
GL_RENDERER: Apple M5 Max
pngcheck: ok
home path: $HOME/Library/Application Support/Quakes on Mac
mac path: /Users/secretuser/Quake/id1
linux path: /home/secretlinux/Quake/id1
escaped {"home":"\/Users\/secretuser\/Quake","mount":"\/home\/secretlinux\/Quake"}
session=keyleak1 ticket: keyleak2 crashReporterKey="keyleak3"
two bearer keyleak4 and bearer keyleak5
rcon_password "hunter2"
password=topsecret
Authorization: Bearer tok_supersecret99
Authorization: Basic dXNlcjpwYXNz
userinfo \name\FragMaster\password\infosecret99\team\red
Connected to 203.0.113.42:27500
ipv6 peer 2001:db8:85a3::8a2e:370:7334
loopback 127.0.0.1:27500
steamid 76561198012345678 email player@example.org
jwt eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.abc123def456
Serial Number: C02XYZ123456
host secretmac
say hello private chat
FragMaster: gg wp private line
(Mate) [ra]: quad soon private line
FragMaster entered the game
EOF
printf 'qconsole loaded from /Users/secretuser/Quake/qw\nrcon_password "qconsecret"\nFragMaster: console chat line\n(Mate): team chat line\nFragMaster rides rocket\n' >"$q1m/game/qw/qconsole.log"
printf 'ezquake 3.6.9, q1mtl test-build\n' >"$q1m/bin/VERSION"
mkdir -p "$q1m/sp/profiles/classic/id1"
print -r -- '_cl_name "RangerSolo"' >"$q1m/sp/profiles/classic/id1/ironwail.cfg"
cat >"$QL_WORK/logs/q1-metal-sp.log" <<EOF
iwmtl: init complete
UDP4 Initialized on 192.0.2.77
Using profile /Users/secretuser/Library/Application Support/Quakes on Mac/games/quake-metal/sp/profiles/classic
rcon_password "spsecret"
CoopFriend entered the game
player renamed to LateNick
EarlyNick: chat line before the rename
EarlyNick renamed to NextNick
RangerSolo entered the game
RangerSolo: solo chat line
CoopFriend: coop chat line
LateNick: renamed chat line
player: default chat line
RangerSolo was slain by CoopFriend
LateNick left the game with 3 frags
EOF
diag_zip="$box/diag/q1m-diag.zip"
zip_out=$(Q1M_COLLECT_SKIP_SYS=1 Q1M_COLLECT_USER=secretuser Q1M_COLLECT_HOSTNAME=secretmac q_no_rt collect-logs "$diag_zip")
is "collect-logs prints exact .zip path" "$zip_out" "$diag_zip"
ok "collect-logs writes valid zip archive" eval '[[ -f "$diag_zip" ]] && unzip -tq "$diag_zip"'
diag_extract="$box/diag-extract"
rm -rf "$diag_extract"; mkdir -p "$diag_extract"
unzip -q "$diag_zip" -d "$diag_extract"
diag_root=("$diag_extract"/Quake-Native-logs-*(N/[1]))
ok "collect-logs packages q1-metal.log, qconsole.log, VERSION, source.conf, prefs.conf, system-info.txt with zero leaked files" eval '
  [[ -d "${diag_root[1]:-}" &&
     -f "${diag_root[1]}/logs/q1-metal.log" &&
     -f "${diag_root[1]}/logs/q1-metal-sp.log" &&
     -f "${diag_root[1]}/logs/qconsole.log" &&
     -f "${diag_root[1]}/VERSION" &&
     -f "${diag_root[1]}/source.conf" &&
     -f "${diag_root[1]}/prefs.conf" &&
     -f "${diag_root[1]}/system-info.txt" &&
     ! -e "${diag_root[1]}/left-out.txt" ]]'
ok "collect-logs redacts home, usernames to /Users/<user>, and player name to PLAYER" eval '
  grep -qF "/Users/<user>/Library/Application Support/Quakes on Mac" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "/Users/<user>/Quake/id1" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "\"home\":\"\\/Users\\/<user>\\/Quake\"" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "/Users/<user>/Quake/qw" "${diag_root[1]}/logs/qconsole.log" &&
  grep -qF "PLAYER entered the game" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "PLAYER rides rocket" "${diag_root[1]}/logs/qconsole.log"'
ok "collect-logs strips all credentials, userinfo secrets, tokens, IPs, SteamIDs, emails, JWTs, serials, QW chat, player names, hostnames" eval '
  ! grep -rnE "secretuser|secretlinux|secretmac|hunter2|topsecret|keyleak|qconsecret|infosecret99|tok_supersecret99|dXNlcjpwYXNz|203\.0\.113\.42|2001:db8:85a3|76561198012345678|player@example\.org|eyJhbGci|C02XYZ123456|hello private chat|gg wp private|quad soon private|console chat line|team chat line|FragMaster" "${diag_root[1]}" &&
  grep -qF "127.0.0.1:27500" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "version 1.2.3.4" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "vsync: Failed to disable vsync on display" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "GL_RENDERER: Apple M5 Max" "${diag_root[1]}/logs/q1-metal.log" &&
  grep -qF "pngcheck: ok" "${diag_root[1]}/logs/q1-metal.log"'
ok "collect-logs keeps the single player log without names, chat, paths, addresses or secrets" eval '
  spl="${diag_root[1]}/logs/q1-metal-sp.log"
  ! grep -rnE "RangerSolo|CoopFriend|LateNick|EarlyNick|NextNick|chat line|secretuser|spsecret|192\.0\.2\.77" "${diag_root[1]}" &&
  grep -qxF "iwmtl: init complete" "$spl" &&
  grep -qF "Using profile /Users/<user>/Library" "$spl" &&
  grep -qxF "PLAYER entered the game" "$spl" &&
  grep -qxF "PLAYER renamed to PLAYER" "$spl" &&
  grep -qxF "PLAYER was slain by PLAYER" "$spl" &&
  grep -qxF "PLAYER left the game with 3 frags" "$spl"'
leaks() {
  local out
  out=$(Q1M_BUNDLE_ID=test zsh -c '
    source <(sed -n "/^COLLECT_AWK=/,/^collect_add_log() {/p" "$1" | sed "\$d")
    print -r -- "$2" >"$3"
    : >"$3.none"
    collect_leak_check "$3" 0 "$3.none" "$3.none" "$3.none" "" "$3.none" "$3.none" && print clean || print leaked
  ' leaks "$here/q1-metal.zsh" "$1" "$box/leak-line")
  print -r -- "$out"
}
for line in '\/Users\/someone\/Quake' '\/home\/someone\/Quake' 'bearer REDACTED bearer abc123' \
  'passwd=x1' 'pwd=x1' 'ticket=x1' 'session=x1' 'secret=x1' 'crashReporterKey: x1' 'deviceIdentifierForVendor: x1' \
  'bootSessionUUID: x1' 'sleepWakeUUID: x1' 'token "x1"' '\cl_guid\x1' 'peer 203.0.113.4' 'peer 2001:db8::7'; do
  is "the leak check stops: $line" "$(leaks "$line")" leaked
done
for line in '\/Users\/<user>\/Quake' 'authorization: bearer REDACTED' 'session=REDACTED password="REDACTED"' 'version 1.2.3.4'; do
  is "the leak check passes: $line" "$(leaks "$line")" clean
done
diag_dir="$box/diag-dir"
mkdir -p "$diag_dir"
dir_zip=$(Q1M_COLLECT_SKIP_SYS=1 Q1M_COLLECT_USER=secretuser Q1M_COLLECT_HOSTNAME=secretmac q_no_rt collect-logs "$diag_dir")
ok "collect-logs <dest_dir> writes timestamped zip inside destination directory" eval '[[ "$dir_zip" == "$diag_dir"/Quake-Native-logs-*.zip && -f "$dir_zip" ]]'

ok "zero Wine invocations during discovery and use" test ! -e "$box/wine.calls"
ok "zero git/perl/python/shasum invocations during source/check/use/pref/config/collect-logs" test ! -e "$box/runtime.calls"

if [[ "$(uname -s)" == Darwin ]]; then
  stale_app="$box/stale/QuakeNative.app"
  stale_bin="$box/stale-bin"
  mkdir -p "$stale_bin"
  Q1M_APP="$stale_app" q bundle-conf >/dev/null
  install_standin "$stale_app"
  printf 'MTLB\0\0\0\0' >"$stale_app/Contents/Resources/q1mtl.metallib"
  cp "$box/ezquake.stand-in" "$stale_bin/ezquake"
  chmod +x "$stale_bin/ezquake"
  printf 'MTLB\0\0\0\0' >"$stale_bin/q1mtl.metallib"
  touch -t 202501010000 "$stale_bin/ezquake" "$stale_bin/q1mtl.metallib"
  touch -t 202501020000 "$stale_app/Contents/MacOS/ezquake" "$stale_app/Contents/Resources/q1mtl.metallib"
  ok "play accepts fresh bundle when Q1M_BIN is not newer" env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play
  touch -t 202501030000 "$stale_bin/ezquake"
  stale_out=$(env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play 2>&1 || true)
  ok "play refuses stale bundle after newer ezquake build" eval '! env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play && has "$stale_out" "run scripts/q1-metal.zsh install"'
  touch -t 202501010000 "$stale_bin/ezquake"
  for f in MacOS/ironwail Resources/iwmtl.metallib; do
    print x >"$iw/${f:t}"
    print x >"$stale_app/Contents/$f"
    touch -t 202501010000 "$iw/${f:t}"
    ok "play accepts ${f:t} that is not newer" env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play
    touch "$iw/${f:t}"
    touch -t 202501020000 "$stale_app/Contents/$f"
    stale_out=$(env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play 2>&1 || true)
    ok "play refuses stale bundle after newer ${f:t} build" has "$stale_out" "is older than $iw/${f:t}: run scripts/q1-metal.zsh install"
    touch -t 202501010000 "$iw/${f:t}"
  done
  touch -t 202501030000 "$stale_bin/q1mtl.metallib"
  stale_out=$(env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play 2>&1 || true)
  ok "play refuses stale bundle after newer q1mtl.metallib build" eval '! env Q1M_APP="$stale_app" Q1M_BIN="$stale_bin" Q1M_TEST_OPEN=true "$here/q1-metal.zsh" play && has "$stale_out" "run scripts/q1-metal.zsh install"'
fi

if [[ "$(uname -s)" != Darwin ]]; then
  aud="$box/audit/QuakeNative.app"
  ar="$aud/Contents/Resources"
  audit_app() {
    local clean="$box/audit/clean ${1:-shared}"
    if [[ ! -d "$clean" ]]; then
      make_audit_app "$@"
      cp -R "$aud" "$clean"
    fi
    rm -rf "$aud"
    cp -R "$clean" "$aud"
  }
  make_audit_app() {
    rm -rf "$aud"
    Q1M_BUNDLE=${1:-shared} Q1M_APP="$aud" q bundle-conf >/dev/null
    cp "$aud/Contents/MacOS/launch" "$aud/Contents/MacOS/ezquake"
    printf 'MTLB\0\0\0\0' >"$ar/q1mtl.metallib"
    print -r -- "ezquake 3.6.9, q1mtl test" >"$ar/VERSION"
    : >"$ar/ezquake.icns"
    [[ "${1:-}" != pack ]] || return 0
    cp "$aud/Contents/MacOS/launch" "$aud/Contents/MacOS/ironwail"
    printf 'MTLB\0\0\0\0' >"$ar/iwmtl.metallib"
    cat "$iw/VERSION" >>"$ar/VERSION"
    cp -R "$iw/licenses" "$ar/Licenses"
  }
  rejects() {
    local what=$1 says=$2 out code
    audit_app ${4:-shared}
    eval "$3"
    out=$(q check "$aud"); code=$?
    ok "check <bundle> rejects $what" eval '(( code )) && has "$out" "$says"'
  }
  audit_app
  ok "check <bundle> passes clean shared bundle" q check "$aud"
  audit_app pack
  ok "check <bundle> passes clean pack bundle" q check "$aud"
  for f in MacOS/ironwail Helpers/q1-sp; do rejects "a missing ${f:t}" "missing executable Contents/$f" "rm '$aud/Contents/$f'"; done
  for f in qw sp; do rejects "a missing launcher-$f.conf" "missing Contents/Resources/launcher-$f.conf" "rm '$ar/launcher-$f.conf'"; done
  for f in q1mtl iwmtl; do
    rejects "a missing $f.metallib" "missing valid $f.metallib" "rm '$ar/$f.metallib'"
    rejects "a bad $f.metallib" "missing valid $f.metallib" "printf BAD! >'$ar/$f.metallib'"
  done
  for f in $notices; do rejects "a missing $f" "missing Ironwail notice $f" "rm '$ar/Licenses/$f'"; done
  rejects "a VERSION without Ironwail" "VERSION does not name" "sed -i '/^ironwail /d' '$ar/VERSION'"
  rejects "profiles with sp first" "must list the profiles qw and sp" "sed -i -e '/^profile qw/d' -e 's/^profile sp/profile sp\nprofile qw/' '$ar/launcher.conf'"
  for f in Id1/PAK0.PAK QuakeEX.kpf start.bsp; do rejects "game data ($f)" "has game data" "mkdir -p '$ar/Id1'; : >'$ar/$f'"; done
  for f in Frameworks/libFLAC.dylib MacOS/ironwail-test Helpers/.extra; do
    rejects "unexpected code ($f)" "unexpected code: $f" "mkdir -p '$aud/Contents/${f:h}'; : >'$aud/Contents/$f'"
  done
  print 'void glClear(void) {} int main(void) { glClear(); return 0; }' >"$box/gl.c"
  print 'int main(void) { return 0; } const char *leak(void) { return "/Users/buildhost/repo"; }' >"$box/leak.c"
  for f in gl leak; do cc -o "$box/$f" "$box/$f.c"; done
  for f in ezquake ironwail; do
    rejects "GL symbols in $f" "$f has forbidden symbols" "cp '$box/gl' '$aud/Contents/MacOS/$f'"
    rejects "a build path in $f" "MacOS/$f" "cp '$box/leak' '$aud/Contents/MacOS/$f'"
  done
  for f in launcher launcher-qw launcher-sp; do
    rejects "a build path in $f.conf" "$f.conf: 1 leaked" "print 'env LEAK=/Users/buildhost/repo' >>'$ar/$f.conf'"
    rejects "OpenGL in $f.conf" "forbidden GL/glmt" "print 'env X=opengl' >>'$ar/$f.conf'"
  done
  rejects "Ironwail shaders in a pack" "without profiles carries Contents/Resources/iwmtl.metallib" "printf MTLB >'$ar/iwmtl.metallib'" pack
  rejects "an Ironwail notice in a pack" "without profiles carries Contents/Resources/Licenses/Ironwail-GPL-2.0.txt" "mkdir -p '$ar/Licenses'; : >'$ar/Licenses/Ironwail-GPL-2.0.txt'" pack
  rejects "Ironwail in a pack" "unexpected code: MacOS/ironwail" "cp '$aud/Contents/MacOS/launch' '$aud/Contents/MacOS/ironwail'" pack
fi

if (( portable )); then
lic_root="$box/lic-sandbox"
lic_app="$lic_root/Quake Native.app"
mkdir -p "$lic_app/Contents/MacOS" "$lic_app/Contents/Resources/Fonts" \
  "$lic_root/src" "$lic_root/sdl" "$lic_root/build/q1m-vcpkg/arm64-osx/share/libpng"
: >"$lic_app/Contents/MacOS/FirstStart"
print -r -- "ezquake gpl2" >"$lic_root/src/LICENSE"
print -r -- "sdl2 zlib" >"$lic_root/sdl/LICENSE.txt"
print -r -- "sparkle mit" >"$lic_root/sparkle-LICENSE"
print -r -- "libpng notice" >"$lic_root/build/q1m-vcpkg/arm64-osx/share/libpng/copyright"
run_put_licenses() {
  local target_app="$1"; shift
  zsh -c '
    set -euo pipefail
    Q1M_SRC="$1"; Q1M_SDL="$2"; Q1M_BUILD="$3"; SHARED="$4"; SPARKLE_LICENSE="$5"
    EZQUAKE_VERSION=3.6.9; EZQUAKE_COMMIT=b2d448f2; SDL2_VERSION=2.32.10; Q1M_PACK="$8"; Q1M_IW_BUILD="$9"
    eval "$(sed -n "/^put_licenses() {$/,/^}$/p" "$6")"
    put_licenses "$7"
  ' _ "$lic_root/src" "$lic_root/sdl" "$lic_root/build" "$shared" "$lic_root/sparkle-LICENSE" "$here/q1-metal.zsh" "$target_app" "$1" "$iw"
}
ok "put_licenses stages launcher-kit-MIT.txt and all bundled licenses when FirstStart is present" eval '
  run_put_licenses "$lic_app" 0 &&
  [[ -s "$lic_app/Contents/Resources/Licenses/ezQuake-GPL-2.0.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/applauncher-LGPL-2.1.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/launcher-kit-MIT.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/SDL2-zlib.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/BarlowCondensed-OFL.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/Sparkle-LICENSE.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/libpng-copyright.txt" &&
     -s "$lic_app/Contents/Resources/Licenses/README.txt" ]] &&
  cmp -s "$shared/kit/LICENSE" "$lic_app/Contents/Resources/Licenses/launcher-kit-MIT.txt" &&
  cmp -s "$shared/applauncher/LICENSE" "$lic_app/Contents/Resources/Licenses/applauncher-LGPL-2.1.txt" &&
  grep -qF "launcher-kit-MIT.txt" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "Shared SwiftUI launcher kit: MIT License." "$lic_app/Contents/Resources/Licenses/README.txt"'

is "Ironwail notices in LICENSING.md" $#notices 16
for n in $notices; do
  ok "put_licenses stages and lists $n" eval '
    cmp "$iw/licenses/$n" "$lic_app/Contents/Resources/Licenses/$n" && grep -qF "$n" "$lic_app/Contents/Resources/Licenses/README.txt"'
done

lic_pack="$lic_root/Pack.app"
mkdir -p "$lic_pack/Contents/MacOS" "$lic_pack/Contents/Resources"
ok "put_licenses omits launcher-kit-MIT.txt and BarlowCondensed-OFL.txt when FirstStart and Fonts are absent" eval '
  run_put_licenses "$lic_pack" 1 &&
  [[ -s "$lic_pack/Contents/Resources/Licenses/ezQuake-GPL-2.0.txt" &&
     -s "$lic_pack/Contents/Resources/Licenses/applauncher-LGPL-2.1.txt" &&
     -s "$lic_pack/Contents/Resources/Licenses/SDL2-zlib.txt" &&
     ! -e "$lic_pack/Contents/Resources/Licenses/Ironwail-GPL-2.0.txt" &&
     ! -e "$lic_pack/Contents/Resources/Licenses/launcher-kit-MIT.txt" &&
     ! -e "$lic_pack/Contents/Resources/Licenses/BarlowCondensed-OFL.txt" ]] &&
  ! grep -qE "launcher-kit-MIT.txt|Ironwail" "$lic_pack/Contents/Resources/Licenses/README.txt"'
fi

rel_script="$here/release/quake-native.zsh"
version=$(sed -n "s/^version=//p" "$rel_script")
ok "quake-native.zsh rejects unknown option and extra arguments" eval '
  ! zsh "$rel_script" --bogus &&
  ! zsh "$rel_script" --dry-run extra'
for bad_repo in "bad" "a/b/c" "../evil" "jdrly/.." "https://github.com/jdrly/onmac-io" "bad repo/name"; do
  out=$(Q1M_RELEASE_REPO="$bad_repo" zsh "$rel_script" --dry-run 2>&1 || true)
  ok "quake-native.zsh rejects invalid Q1M_RELEASE_REPO ($bad_repo)" eval '
    ! Q1M_RELEASE_REPO="$bad_repo" zsh "$rel_script" --dry-run &&
    has "$out" "invalid owner/repository"'
done
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  out=$(env -u Q1M_RELEASE_REPO zsh "$rel_script" --dry-run 2>&1 || true)
  ok "quake-native.zsh passes repo, entitlements, and release notes checks before Darwin gate" eval '
    ! env -u Q1M_RELEASE_REPO zsh "$rel_script" --dry-run &&
    has "$out" "requires an Apple Silicon Mac"'
  says="requires an Apple Silicon Mac"
else
  says="Developer ID Application"
fi
owner_done="$box/owner.txt"
cut -d" " -f1 "$repo/iwmtl/owner.txt" | sed 's/$/ pass 2026-12-22 test/' >"$owner_done"
sed '$s/ pass / fail /' "$owner_done" >"$box/owner-failed.txt"
for mode in "" --sign-only --no-notarize; do
  for owner in "$box/none.txt" "$box/owner-failed.txt"; do
    out=$(env -u IDENTITY IW_OWNER="$owner" zsh "$rel_script" $mode 2>&1 </dev/null); code=$?
    ok "quake-native.zsh ${mode:-release} refuses ${owner:t:r} owner checks" eval '(( code )) && has "$out" "finish the owner checks"'
  done
  out=$(env -u IDENTITY IW_OWNER="$owner_done" zsh "$rel_script" $mode 2>&1 </dev/null); code=$?
  ok "quake-native.zsh ${mode:-release} accepts complete owner checks" eval '(( code )) && has "$out" "$says" && ! has "$out" "finish the owner checks"'
  out=$(env Q1M_PREBUILT=1 IW_OWNER="$owner_done" zsh "$rel_script" $mode 2>&1 </dev/null); code=$?
  ok "quake-native.zsh ${mode:-release} refuses prebuilt parts" eval '(( code )) && has "$out" "only for --dry-run"'
done

if (( portable )); then
feed="$box/feed" feed_prefix="https://github.com/jdrly/onmac-io/releases/download/quake1-v$version/"
mkdir -p "$feed"
print -r -- "a disk image" >"$feed/Quake-Native-$version.dmg"
make_feed() {
  local signature
  signature=$(head -c 64 /dev/zero | base64 | tr -d '\n')
  cat <<XML
<?xml version="1.0" standalone="yes"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0"><channel><title>Quake Native</title>
<item><title>$version</title><sparkle:version>$version</sparkle:version><sparkle:shortVersionString>$version</sparkle:shortVersionString>
<sparkle:minimumSystemVersion>15.0</sparkle:minimumSystemVersion><sparkle:hardwareRequirements>arm64</sparkle:hardwareRequirements>
<description sparkle:format="markdown"><![CDATA[$(<"$repo/release/release-notes/$version.md")
]]></description>
<enclosure url="${feed_prefix}Quake-Native-$version.dmg" length="13" type="application/octet-stream" sparkle:edSignature="$signature"/></item>
</channel></rss>
XML
}
check_feed() { python3 -B "$here/release/check-feed.py" "$feed/appcast.xml" "$feed/Quake-Native-$version.dmg" "$repo/release/release-notes/$version.md" "$version" "$feed_prefix" 2>&1; }
make_feed >"$feed/appcast.xml"
ok "check-feed.py accepts a feed for this release" check_feed
for bad in \
  "version|s|sparkle:version>$version|sparkle:version>1.0.0|" \
  "shortVersionString|s|String>$version|String>1.0.0|" \
  "minimumSystemVersion|s|15.0</|14.0</|" \
  "hardwareRequirements|s|>arm64<|>x86_64<|" \
  "the description|s|^- \*\*Campaigns|- Campaigns|" \
  "the download|s|quake1-v$version/Quake|quake2-v$version/Quake|" \
  "the length|s|length=\"13\"|length=\"14\"|" \
  "the signature length|s| sparkle:edSignature=\"[^\"]*\"||" \
  "the number of updates|s|</channel>|<item/></channel>|"; do
  make_feed | sed "${bad#*|}" >"$feed/appcast.xml"
  out=$(check_feed); code=$?
  ok "check-feed.py checks ${bad%%|*}" eval '(( code )) && has "$out" "appcast.xml: ${bad%%|*} is "'
done

rel_box="$box/rel-sandbox/games/quake"
mkdir -p "$rel_box/scripts/release" "$rel_box/release/release-notes"
cp "$rel_script" "$rel_box/scripts/release/quake-native.zsh"
cp "$here/release/quake-native.entitlements.plist" "$rel_box/scripts/release/quake-native.entitlements.plist"
out=$(zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run 2>&1 || true)
ok "quake-native.zsh fails when release-notes/$version.md is missing" eval '
  ! zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run &&
  has "$out" "missing or empty release notes"'
: >"$rel_box/release/release-notes/$version.md"
out=$(zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run 2>&1 || true)
ok "quake-native.zsh fails when release-notes/$version.md is empty" eval '
  ! zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run &&
  has "$out" "missing or empty release notes"'
print -r -- "## Quake Native" >"$rel_box/release/release-notes/$version.md"
out=$(zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run 2>&1 || true)
ok "quake-native.zsh fails when release-notes/$version.md first line omits version" eval '
  ! zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run &&
  has "$out" "first line does not mention $version"'
cp "$repo/release/release-notes/$version.md" "$rel_box/release/release-notes/$version.md"
cat >"$rel_box/scripts/release/quake-native.entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict><key>com.apple.security.cs.allow-jit</key><true/></dict>
</plist>
PLIST
out=$(zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run 2>&1 || true)
ok "quake-native.zsh fails when entitlements plist is non-empty" eval '
  ! zsh "$rel_box/scripts/release/quake-native.zsh" --dry-run &&
  has "$out" "empty plist dict"'
fi

print -r -- "$checks checks, $failures failures"
[[ -n "${1:-}" ]] || rm -rf "$box"
(( failures == 0 ))
