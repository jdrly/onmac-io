#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
export Q3N_FIRSTSTART=0
unset Q3N_BUNDLE Q3N_APP Q3N_DATA Q3N_HOME Q3N_STORE Q3N_WORK Q3N_FEED_URL Q3N_ED_PUBLIC_KEY Q3N_APP_VERSION \
  Q3N_STEAM_DEPOT Q3N_STEAM_TA_DEPOT Q3N_STEAM_Q3_DIR Q3N_STEAM_TA_DIR Q3N_FPS Q3N_MOD Q3N_SPARKLE \
  Q3N_BUILD_LOCK Q3N_SIGN_IDENTITY Q3N_ENTITLEMENTS Q3N_LAUNCH_BIN Q3N_LAUNCH_DIRECT Q3N_LAUNCH_FOREGROUND \
  Q3N_WINDOW Q3N_OPEN Q3N_MOD_ARCHIVE_OVERRIDE Q3M_DEBUG Q3M_STATS MTL_HUD_ENABLED QL_LOGS QL_DOWNLOADS QL_FPS MACOSX_DEPLOYMENT_TARGET \
  QOM_LOGS QOM_ROOT QOM_SHARED

portable=1
if [[ "${1:-}" == --darwin ]]; then
  [[ "$(uname -s)" == Darwin ]] || { print -u2 -r -- "--darwin runs the macOS part of this test on a Mac"; exit 1; }
  portable=0
  shift
fi

box="${1:-${TMPDIR:-/tmp}/q3-native bundle test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/user home"
mkdir -p "$HOME"
export QL_WORK="$box/work dir"
export Q3N_BUNDLE_ID=cz.jandrly.quakeonmac.quake3.test
export Q3N_BUNDLE_NAME="Quake III Native test"

case "$(uname -m)" in
  arm64|aarch64) arch=aarch64 ;;
  x86_64|amd64)  arch=x86_64 ;;
  *)             arch="$(uname -m)" ;;
esac
EXE="quake3e.$arch"

q3n="$QL_WORK/q3-native"
store="$q3n/data"
q3home="$HOME/Library/Application Support/Quake3"
q() { "$here/q3-native.zsh" "$@" 2>&1; }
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
sized() { mkdir -p "${1:h}"; : >"$1"; truncate -s "$2" "$1" 2>/dev/null || dd if=/dev/zero of="$1" bs=1 count=0 seek="$2" 2>/dev/null; }
sized_zip() {
  local f=$1 sz=${2:-256}
  sized "$f" "$sz"
  printf 'PK\003\004' | dd of="$f" bs=1 count=4 conv=notrunc 2>/dev/null
  printf 'PK\005\006' | dd of="$f" bs=1 count=4 seek=$((sz - 22)) conv=notrunc 2>/dev/null
}
make_baseq3_paks() {
  local dir=$1 max=${2:-8} sz=${3:-256} i
  mkdir -p "$dir"
  for (( i = 0; i <= max; i++ )); do
    sized_zip "$dir/pak${i}.pk3" $((sz + i * 16))
  done
}
make_missionpack_paks() {
  local dir=$1 max=${2:-3} sz=${3:-192} i
  mkdir -p "$dir"
  for (( i = 0; i <= max; i++ )); do
    sized_zip "$dir/pak${i}.pk3" $((sz + i * 16))
  done
}
pl() { sed -n "s|.*<key>$1</key><string>\([^<]*\)</string>.*|\1|p" "$2"; }

cat >"$box/q3e.stand-in" <<'GAME'
#!/bin/sh
echo "HOME=$HOME"
echo "Q3M_PRESENT=$Q3M_PRESENT"
echo "Q3M_ONE_ON_ITS_WAY=$Q3M_ONE_ON_ITS_WAY"
echo "Q3M_DEBUG=$Q3M_DEBUG"
echo "Q3M_STATS=$Q3M_STATS"
echo "Q3M_METALLIB=$Q3M_METALLIB"
echo "MTL_HUD_ENABLED=$MTL_HUD_ENABLED"
echo "SDL_SPACES=$SDL_VIDEO_MAC_FULLSCREEN_SPACES"
echo "Q3N_WORK=$Q3N_WORK"
echo "Q3N_STORE=$Q3N_STORE"
echo "Q3N_HOME=$Q3N_HOME"
echo "QOM_LOGS=$QOM_LOGS"
echo "FOLDER=$APPLAUNCHER_FOLDER"
prev=
for a in "$@"; do
  echo "arg=$a"
  case "$prev" in fs_basepath|fs_homepath|fs_game|ch_file|cl_renderer|com_maxfps|r_swapInterval|r_fullscreen|r_mode|logfile)
    echo "cvar:$prev=$a"
    ;;
  esac
  prev=$a
done
GAME
chmod +x "$box/q3e.stand-in"
install_standin() { cp "$box/q3e.stand-in" "$1/Contents/MacOS/$EXE"; chmod +x "$1/Contents/MacOS/$EXE"; }

mkdir -p "$box/no-wine"
for t in wine wineserver; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 98\n' "$box/wine.calls" >"$box/no-wine/$t"
  chmod +x "$box/no-wine/$t"
done
export PATH="$box/no-wine:$PATH"

ok "checkout bundle-conf compiles applauncher from ../shared/applauncher/applauncher.c" q bundle-conf
app="$q3n/Quake3Native.app"
conf="$app/Contents/Resources/launcher.conf"
plist="$app/Contents/Info.plist"
ok "checkout bundle has launch, Info.plist, PkgInfo, launcher.conf" eval '[[ -x "$app/Contents/MacOS/launch" && -f "$plist" && -f "$app/Contents/PkgInfo" && -f "$conf" ]]'
is "checkout Info.plist CFBundleExecutable" "$(pl CFBundleExecutable "$plist")" "launch"
is "checkout Info.plist CFBundleShortVersionString" "$(pl CFBundleShortVersionString "$plist")" "$(sed -n 's/^APP_VERSION=//p' "$repo/scripts/release/quake3-native.zsh")-dev"
is "checkout Info.plist LSApplicationCategoryType" "$(pl LSApplicationCategoryType "$plist")" "public.app-category.action-games"
is "checkout Info.plist LSMinimumSystemVersion (no FirstStart)" "$(pl LSMinimumSystemVersion "$plist")" "15.0"
ok "checkout Info.plist has LSSupportsGameMode, NSHighResolutionCapable, NSDesktopFolderUsageDescription" eval '
  grep -q "<key>LSSupportsGameMode</key><true/>" "$plist" &&
  grep -q "<key>NSHighResolutionCapable</key><true/>" "$plist" &&
  [[ "$(pl NSDesktopFolderUsageDescription "$plist")" == "Collect Logs saves its zip file to your Desktop." ]]'
ok "checkout bundle without FirstStart has no window or gate lines" eval '! grep -q -E "^(window|gate|window-if|daily) " "$conf" && [[ ! -e "$app/Contents/MacOS/FirstStart" ]]'
ok "checkout launcher.conf sets Q3M_PRESENT, Q3M_ONE_ON_ITS_WAY, Q3M_METALLIB, Q3N_FPS, args-env Q3N_LAUNCH_ARGS, and no Q3M_STATS/Q3M_DEBUG/glmt" eval '
  grep -q -F -x "run $EXE" "$conf" &&
  grep -q -F -x "env Q3M_PRESENT=async" "$conf" &&
  grep -q -F -x "env Q3M_ONE_ON_ITS_WAY=1" "$conf" &&
  grep -q -F -x "env Q3N_FPS=125" "$conf" &&
  grep -q -F -x "env Q3M_METALLIB=\${APPLAUNCHER_FOLDER}/../Resources/q3mtl.metallib" "$conf" &&
  grep -q -F -x "args-env Q3N_LAUNCH_ARGS" "$conf" &&
  ! grep -q -E "Q3M_STATS|Q3M_DEBUG|GLMT_|opengl1|libglmt" "$conf"'
install_standin "$app"

start_app() {
  local bundle=$1; shift
  env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$@" "$bundle/Contents/MacOS/launch" 2>&1
}

out=$(start_app "$app"); code=$?
ok "missing baseq3/pak0.pk3 everywhere: refuses with alert and does not start game" eval '(( code == 1 )) && has "$out" "None of the game'\''s folders has baseq3/pak0.pk3." && [[ ! -s "$QL_WORK/logs/q3-native.log" ]]'

out=$(start_app "$app" "QOM_LOGS="); code=$?
ok "empty QOM_LOGS handed over: refuses naming QOM_LOGS" eval '(( code == 1 )) && has "$out" "(QOM_LOGS)" && [[ ! -e /q3-native.log ]]'

appbundle_depot="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2200/depot_2201"
flat_depot="$HOME/Library/Application Support/Steam/steamapps/content/app_2200/depot_2201"
appbundle_ta_depot="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2350/depot_2351"
flat_ta_depot="$HOME/Library/Application Support/Steam/steamapps/content/app_2350/depot_2351"
appbundle_steam="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/common/Quake 3 Arena"
flat_steam="$HOME/Library/Application Support/Steam/steamapps/common/Quake 3 Arena"

is "fresh sandbox: depot=absent" "$(value depot)" "absent"
is "fresh sandbox: default depot_dir matches platform" "$(value depot_dir)" "$([[ "$(uname -s)" == Darwin ]] && print -r -- "$appbundle_depot" || print -r -- "$flat_depot")"
is "fresh sandbox: ta_depot=absent" "$(value ta_depot)" "absent"
is "fresh sandbox: default ta_depot_dir matches platform" "$(value ta_depot_dir)" "$([[ "$(uname -s)" == Darwin ]] && print -r -- "$appbundle_ta_depot" || print -r -- "$flat_ta_depot")"
is "fresh sandbox: steam=absent" "$(value steam)" "absent"
is "fresh sandbox: ready=0" "$(value ready)" "0"
is "fresh sandbox: baseq3_ready=0" "$(value baseq3_ready)" "0"
is "fresh sandbox: missionpack_ready=0" "$(value missionpack_ready)" "0"

make_baseq3_paks "$flat_depot/baseq3" 3
is "partial depot (pak0..pak3 only) reports depot=downloading" "$(value depot)" "downloading"
is "partial depot reports depot_paks=4" "$(value depot_paks)" "4"
ok "partial depot refuses use depot" eval '! q use depot'

make_baseq3_paks "$flat_depot/baseq3" 8
sized "$flat_depot/baseq3/pak4.pk3" 512
printf 'PK\003\004' | dd of="$flat_depot/baseq3/pak4.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "depot with invalid ZIP pak4.pk3 (missing EOCD) reports depot=downloading" "$(value depot)" "downloading"
is "depot with invalid ZIP pak4.pk3 reports depot_paks=8" "$(value depot_paks)" "8"
ok "depot with invalid ZIP pak4.pk3 refuses use depot" eval '! q use depot'

sized_zip "$flat_depot/baseq3/pak4.pk3" 512
printf 'x' >"$flat_depot/depot.tmp"
is "depot with .tmp temp file reports depot=downloading" "$(value depot)" "downloading"
ok "depot with .tmp temp file refuses use depot" eval '! q use depot'
rm -f "$flat_depot/depot.tmp"

printf 'x' >"$flat_depot/baseq3/pak8.pk3.downloading"
is "depot with baseq3/.downloading temp file reports depot=downloading" "$(value depot)" "downloading"
ok "depot with baseq3/.downloading temp file refuses use depot" eval '! q use depot'
rm -f "$flat_depot/baseq3/pak8.pk3.downloading"

printf 'x' >"$flat_depot/baseq3/pak0.pk3.part"
is "depot with baseq3/.part temp file reports depot=downloading" "$(value depot)" "downloading"
rm -f "$flat_depot/baseq3/pak0.pk3.part"

sized_zip "$flat_depot/baseq3/z_unpure_custom.pk3" 256
printf 'seta name "UnknownSourcePlayer"\n' >"$flat_depot/baseq3/q3config.cfg"
printf 'echo unknown-autoexec\n' >"$flat_depot/baseq3/autoexec.cfg"

is "complete flat depot 2200/2201 reports depot=found" "$(value depot)" "found"
is "complete flat depot 2200/2201 reports depot_paks=9" "$(value depot_paks)" "9"
is "live depot is not used before use depot" "$(value data)" ""

mkdir -p "$flat_ta_depot/missionpack"
sized "$flat_ta_depot/missionpack/pak0.pk3" 512
printf 'PK\003\004' | dd of="$flat_ta_depot/missionpack/pak0.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "corrupt Team Arena pak0.pk3 (missing EOCD) reports ta_depot=downloading" "$(value ta_depot)" "downloading"
is "corrupt Team Arena pak0.pk3 reports ta_depot_paks=0" "$(value ta_depot_paks)" "0"

ok "use depot clones baseq3 pak0..pak8 while skipping incomplete Team Arena depot" q use depot
is "after use depot: source=depot" "$(value source)" "depot"
is "after use depot: ready=1" "$(value ready)" "1"
is "after use depot: baseq3_ready=1" "$(value baseq3_ready)" "1"
is "after use depot: baseq3_paks=9" "$(value baseq3_paks)" "9"
is "after use depot: missionpack_ready=0 (incomplete TA skipped)" "$(value missionpack_ready)" "0"
is "after use depot: transparent in_use_path and Steam (macOS)" "$(value in_use_path)|$(value in_use_label)" "$flat_depot|Steam (macOS)"
ok "after use depot: current symlink points to store/depot" eval '[[ -L "$store/current" && "$(readlink "$store/current")" == "$store/depot" ]]'
ok "sv_pure 1 guard: store/depot/baseq3 contains ONLY pak0..pak8 (no z_unpure_custom.pk3, no .cfg)" eval '
  [[ "$(ls -1 "$store/depot/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3,pak1.pk3,pak2.pk3,pak3.pk3,pak4.pk3,pak5.pk3,pak6.pk3,pak7.pk3,pak8.pk3," ]]'
ok "use depot never silently copies unknown q3config.cfg or autoexec.cfg" eval '[[ ! -e "$q3home/baseq3/q3config.cfg" && ! -e "$q3home/baseq3/autoexec.cfg" ]]'
ok "corrupt Team Arena pak0.pk3 refuses import missionpack" eval '! q import missionpack'

if (( portable )); then
rm -f "$flat_ta_depot/missionpack/pak0.pk3"
sized_zip "$flat_ta_depot/missionpack/pak1.pk3" 256
is "Team Arena pak1.pk3 without pak0.pk3 reports ta_depot=downloading" "$(value ta_depot)" "downloading"
ok "Team Arena pak1.pk3 without pak0.pk3 refuses import missionpack" eval '! q import missionpack'

sized_zip "$flat_ta_depot/missionpack/pak0.pk3" 256
sized "$flat_ta_depot/missionpack/pak1.pk3" 256
printf 'PK\003\004' | dd of="$flat_ta_depot/missionpack/pak1.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "Team Arena valid pak0.pk3 + truncated optional pak1.pk3 reports ta_depot=downloading" "$(value ta_depot)" "downloading"
ok "Team Arena valid pak0.pk3 + truncated optional pak1.pk3 refuses import missionpack" eval '! q import missionpack'
rm -f "$flat_ta_depot/missionpack/pak1.pk3"

for suffix in tmp downloading part download; do
  temp_pak="$flat_ta_depot/missionpack/pak0.pk3.$suffix"
  printf 'x' >"$temp_pak"
  is "Team Arena depot with .$suffix temp file reports ta_depot=downloading" "$(value ta_depot)" "downloading"
  ok "Team Arena depot with .$suffix temp file refuses import missionpack" eval '! q import missionpack'
  rm -f "$temp_pak"
done

printf 'seta name "RetailTA"\n' >"$flat_ta_depot/missionpack/q3config.cfg"
sized_zip "$flat_ta_depot/missionpack/z_ta_extra.pk3" 256
is "single-pak Steam Team Arena depot 2350/2351 reports ta_depot=found" "$(value ta_depot)" "found"
is "single-pak Steam Team Arena depot 2350/2351 reports ta_depot_paks=1" "$(value ta_depot_paks)" "1"
ok "import missionpack succeeds for single-pak Steam depot 2350/2351" q import missionpack
is "after single-pak import missionpack: missionpack_ready=1 and missionpack_paks=1" "$(value missionpack_ready):$(value missionpack_paks)" "1:1"
ok "single-pak Steam Team Arena missionpack contains ONLY pak0.pk3 (never q3config.cfg or z_ta_extra.pk3)" eval '
  [[ "$(ls -1 "$store/depot/missionpack" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3," && ! -e "$q3home/missionpack/q3config.cfg" ]]'

make_missionpack_paks "$flat_ta_depot/missionpack" 3
is "multi-pak Team Arena depot reports ta_depot=found" "$(value ta_depot)" "found"
is "multi-pak Team Arena depot reports ta_depot_paks=4" "$(value ta_depot_paks)" "4"
ok "import missionpack imports all 4 validated pak0..pak3 from multi-pak Team Arena folder" q import missionpack
is "after multi-pak import missionpack: missionpack_ready=1 and missionpack_paks=4" "$(value missionpack_ready):$(value missionpack_paks)" "1:4"
ok "multi-pak Team Arena missionpack contains ONLY pak0..pak3 (no q3config.cfg, no z_ta_extra.pk3)" eval '
  [[ "$(ls -1 "$store/depot/missionpack" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3,pak1.pk3,pak2.pk3,pak3.pk3," && ! -e "$q3home/missionpack/q3config.cfg" ]]'
fi

rm -rf "$QL_WORK/logs"
start_app "$app" >/dev/null
out=$(cat "$QL_WORK/logs/q3-native.log" 2>/dev/null)
ok "checkout applauncher: Q3M_PRESENT=async" line "$out" "Q3M_PRESENT=async"
ok "checkout applauncher: Q3M_ONE_ON_ITS_WAY=1" line "$out" "Q3M_ONE_ON_ITS_WAY=1"
ok "checkout applauncher: Q3M_DEBUG and Q3M_STATS unset by default" eval 'line "$out" "Q3M_DEBUG=" && line "$out" "Q3M_STATS="'
ok "checkout applauncher: SDL_VIDEO_MAC_FULLSCREEN_SPACES=1" line "$out" "SDL_SPACES=1"
ok "checkout applauncher: fs_basepath via current link" line "$out" "cvar:fs_basepath=$store/current"
ok "checkout applauncher: fs_homepath is Q3 home" line "$out" "cvar:fs_homepath=$q3home"
ok "checkout applauncher: cl_renderer metal" line "$out" "cvar:cl_renderer=metal"
ok "checkout applauncher: default com_maxfps 125 always passed" line "$out" "cvar:com_maxfps=125"
ok "checkout applauncher: r_swapInterval 0, r_fullscreen 1, r_mode -2" eval 'line "$out" "cvar:r_swapInterval=0" && line "$out" "cvar:r_fullscreen=1" && line "$out" "cvar:r_mode=-2"'
ok "checkout applauncher: APPLAUNCHER_FOLDER points to Contents/MacOS" line "$out" "FOLDER=$app/Contents/MacOS"

rm -rf "$QL_WORK/logs"
start_app "$app" "Q3N_FPS_IN_ARGS=1" "Q3N_LAUNCH_ARGS=+set com_maxfps 0 +set fs_game cpma" "MTL_HUD_ENABLED=1" >/dev/null
out=$(cat "$QL_WORK/logs/q3-native.log" 2>/dev/null)
ok "checkout applauncher: Q3N_LAUNCH_ARGS passes com_maxfps 0 and fs_game cpma" eval 'line "$out" "cvar:com_maxfps=0" && line "$out" "cvar:fs_game=cpma"'
ok "checkout applauncher: Q3N_FPS_IN_ARGS suppresses duplicate com_maxfps" eval '[[ "$(grep -c "^cvar:com_maxfps=" "$QL_WORK/logs/q3-native.log")" == 1 ]]'
ok "checkout applauncher: MTL_HUD_ENABLED passes through" line "$out" "MTL_HUD_ENABLED=1"

if (( portable )); then
rm -rf "$flat_depot" "$flat_ta_depot" "$store/depot" "$store/current"
q use none >/dev/null

make_baseq3_paks "$appbundle_depot/baseq3" 8
make_missionpack_paks "$appbundle_ta_depot/missionpack" 0
printf 'seta name "RetailTA"\n' >"$appbundle_ta_depot/missionpack/q3config.cfg"
is "Steam.AppBundle 2200/2201 depot reports depot=found" "$(value depot)" "found"
is "Steam.AppBundle 2200/2201 depot_dir matches Steam.AppBundle path" "$(value depot_dir)" "$appbundle_depot"
is "Steam.AppBundle 2350/2351 single-pak depot reports ta_depot=found" "$(value ta_depot)" "found"
is "Steam.AppBundle 2350/2351 single-pak depot reports ta_depot_paks=1" "$(value ta_depot_paks)" "1"
is "Steam.AppBundle 2350/2351 depot ta_depot_dir matches Steam.AppBundle path" "$(value ta_depot_dir)" "$appbundle_ta_depot"
ok "use depot imports both baseq3 and single-pak Team Arena from Steam.AppBundle depots" q use depot
is "after Steam.AppBundle use depot: ready=1, missionpack_ready=1, missionpack_paks=1" "$(value ready):$(value missionpack_ready):$(value missionpack_paks)" "1:1:1"
ok "after Steam.AppBundle use depot: missionpack contains ONLY pak0.pk3 (no retail q3config.cfg)" eval '
  [[ "$(ls -1 "$store/depot/missionpack" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3," && ! -e "$q3home/missionpack/q3config.cfg" ]]'
is "after Steam.AppBundle use depot: in_use_path is Steam.AppBundle depot" "$(value in_use_path)|$(value in_use_label)" "$appbundle_depot|Steam (macOS)"
is "explicit Q3N_STEAM_DEPOT isolates from HOME depots" "$(Q3N_STEAM_DEPOT="$box/empty-depot" q source | sed -n 's/^depot=//p')|$(Q3N_STEAM_DEPOT="$box/empty-depot" q source | sed -n 's/^depot_dir=//p')" "absent|$box/empty-depot"

make_baseq3_paks "$flat_depot/baseq3" 8
touch -t 202601010000 "$appbundle_depot/baseq3"/pak*.pk3
touch -t 202601020000 "$flat_depot/baseq3"/pak*.pk3
is "when both 2200/2201 depots are complete, newer flat mtime wins" "$(value depot_dir)" "$flat_depot"
touch -t 202601030000 "$appbundle_depot/baseq3"/pak*.pk3
is "when both 2200/2201 depots are complete, newer Steam.AppBundle mtime wins" "$(value depot_dir)" "$appbundle_depot"
fi

rm -rf "$appbundle_depot" "$flat_depot" "$appbundle_ta_depot" "$store/depot" "$store/current"
q use none >/dev/null

steam_manifest="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/appmanifest_2200.acf"
make_baseq3_paks "$appbundle_steam/baseq3" 8
make_missionpack_paks "$appbundle_steam/missionpack" 3
mkdir -p "${steam_manifest:h}"
printf '"AppState"\n{\n\t"appid"\t\t"2200"\n\t"StateFlags"\t\t"1026"\n}\n' >"$steam_manifest"
is "Steam Quake 3 Arena mid-download (StateFlags=1026) reports steam=downloading" "$(value steam)" "downloading"
ok "Steam mid-download refuses use steam" eval '! q use steam'

printf '"AppState"\n{\n\t"appid"\t\t"2200"\n\t"StateFlags"\t\t"4"\n}\n' >"$steam_manifest"
is "Steam Quake 3 Arena (StateFlags=4) reports steam=found" "$(value steam)" "found"
is "Steam Quake 3 Arena reports steam_dir" "$(value steam_dir)" "$appbundle_steam"
is "Steam Quake 3 Arena reports ta_steam=found" "$(value ta_steam)" "found"
ok "use steam clones baseq3 and missionpack from Steam.AppBundle common/Quake 3 Arena" q use steam
is "after use steam: source=steam ready=1 missionpack_ready=1" "$(value source):$(value ready):$(value missionpack_ready)" "steam:1:1"
is "after use steam: transparent in_use_path and label" "$(value in_use_path)|$(value in_use_label)" "$appbundle_steam|Steam (macOS)"

ok "zero Wine invocations during Steam and depot discovery" test ! -e "$box/wine.calls"

snap() { find "$store" 2>/dev/null | sort | cksum; cksum <"$store/source.conf" 2>/dev/null; }
was=$(snap)
manual_dir="$box/manual q3 data"
make_baseq3_paks "$manual_dir/baseq3" 8
make_missionpack_paks "$manual_dir/missionpack" 0
is "check folder detects single-pak Team Arena" "$(q check folder "$manual_dir" | sed -n 's/^folder_missionpack=//p')" "1"
is "check folder leaves store untouched for single-pak Team Arena" "$(snap)" "$was"
ok "import folder accepts single-pak Team Arena" q import folder "$manual_dir"
is "single-pak folder import is ready with one Team Arena pak" "$(value missionpack_ready):$(value missionpack_paks)" "1:1"
ok "import folder copies the selected missionpack/pak0.pk3" cmp "$manual_dir/missionpack/pak0.pk3" "$store/imported/missionpack/pak0.pk3"
was=$(snap)
make_missionpack_paks "$manual_dir/missionpack" 3
sized_zip "$manual_dir/baseq3/z_should_not_copy.pk3" 256
printf 'seta name "ManualCfg"\n' >"$manual_dir/baseq3/q3config.cfg"
printf 'echo manual-autoexec\n' >"$manual_dir/baseq3/autoexec.cfg"
printf 'ABCD1234EFGH5678\n' >"$manual_dir/baseq3/q3key"

is "check folder with baseq3 + missionpack reports ok and folder_missionpack=1" "$(q check folder "$manual_dir" | sed -n 's/^folder_state=//p'):$(q check folder "$manual_dir" | sed -n 's/^folder_paks=//p'):$(q check folder "$manual_dir" | sed -n 's/^folder_missionpack=//p')" "ok:9:1"
is "check folder accepts direct baseq3 dir" "$(q check folder "$manual_dir/baseq3" | sed -n 's/^folder_state=//p')" "ok"
is "check folder accepts direct pak0.pk3 file path" "$(q check folder "$manual_dir/baseq3/pak0.pk3" | sed -n 's/^folder_state=//p')" "ok"
bad_dir="$box/bad q3 data"
make_baseq3_paks "$bad_dir/baseq3" 5
is "check folder rejects incomplete pak0..pak5" "$(q check folder "$bad_dir" | sed -n 's/^folder_state=//p')" "missing"
is "check folder refuses store copy itself" "$(q check folder "$store/steam/baseq3/pak0.pk3" | sed -n 's/^folder_message=//p')" "That folder is the copy already made."
is "check folder leaves store untouched" "$(snap)" "$was"

ok "import folder clones manual dir into store/imported" q import folder "$manual_dir"
is "after import folder: source=folder ready=1 missionpack_ready=1" "$(value source):$(value ready):$(value missionpack_ready)" "folder:1:1"
is "after import folder: in_use_path and label" "$(value in_use_path)|$(value in_use_label)" "$manual_dir|Existing Quake III Arena folder"
ok "sv_pure 1 guard on import folder: zero non-retail pk3s or cfgs in store/imported/baseq3" eval '
  [[ "$(ls -1 "$store/imported/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3,pak1.pk3,pak2.pk3,pak3.pk3,pak4.pk3,pak5.pk3,pak6.pk3,pak7.pk3,pak8.pk3," ]]'
ok "import folder never silently copies q3config.cfg, autoexec.cfg, or q3key" eval '[[ ! -e "$q3home/baseq3/q3config.cfg" && ! -e "$q3home/baseq3/autoexec.cfg" && ! -e "$q3home/baseq3/q3key" ]]'
ok "use folder refuses bad dir and keeps previous ready source" eval '! q use folder "$bad_dir" && [[ "$(value source)" == folder && "$(value ready)" == 1 ]]'
ok "use none clears source and current symlink while preserving imported copy" eval 'q use none && [[ "$(value source)" == "" && "$(value ready)" == 0 && ! -L "$store/current" && -f "$store/imported/baseq3/pak0.pk3" ]]'
ok "use folder restores ready state from manual_dir" q use folder "$manual_dir"

if (( portable )); then
sized_zip "$q3home/cpma/z-cpma-pak153.pk3" 256
sized_zip "$q3home/osp/z-osp-extra.pk3" 256
sized_zip "$q3home/defrag/zz-defrag.pk3" 256
sized_zip "$q3home/threewave/pak0.pk3" 256
sized_zip "$q3home/excessiveplus/xp.pk3" 256
sized_zip "$q3home/freeze/freeze.pk3" 256
sized_zip "$q3home/urban_terror/ut.pk3" 256
sized_zip "$q3home/my-custom_mod/custom.pk3" 256
mkdir -p "$q3home/screenshots" "$q3home/empty_dir" "$q3home/broken_mod"
printf 'not-a-zip' >"$q3home/broken_mod/corrupt.pk3"

mods_out=$(q mods)
is "mods outputs key=value lines only" "$(print -r -- "$mods_out" | grep -c -v '^[a-z0-9_]*=')" 0
is "mods discovers baseq3, missionpack, 6 well-known mods, and 2 custom mods (ignoring screenshots/empty/broken)" \
  "$(print -r -- "$mods_out" | sed -n 's/^mods_ids=//p')" \
  "baseq3,missionpack,cpma,defrag,excessiveplus,freeze,my-custom_mod,osp,threewave,urban_terror"
is "mods maps friendly display names and title-cased fallbacks" \
  "$(print -r -- "$mods_out" | sed -n 's/^mods_list=//p')" \
  "baseq3:Quake III Arena|missionpack:Team Arena|cpma:CPMA|defrag:DeFRaG|excessiveplus:Excessive Plus|freeze:FreezeTag|my-custom_mod:My Custom Mod|osp:OSP|threewave:Threewave CTF|urban_terror:Urban Terror"
is "mods-dir prints Q3 homepath" "$(q mods-dir)" "$q3home"
open_stub="$box/fake-open"
printf '#!/bin/sh\nprintf "OPEN=%%s\\n" "$1" >"%s"\n' "$box/open.called" >"$open_stub"
chmod +x "$open_stub"
ok "open-mods invokes opener with Q3 mods directory" eval 'Q3N_OPEN="$open_stub" q open-mods >/dev/null && [[ "$(cat "$box/open.called")" == "OPEN=$q3home" ]]'

status_out=$(q status)
is "status outputs strictly key=value lines only" "$(print -r -- "$status_out" | grep -c -v '^[a-z0-9_]*=')" 0
is "status includes mods_count=10" "$(print -r -- "$status_out" | sed -n 's/^mods_count=//p')" "10"
is "status includes missionpack_ready=1" "$(print -r -- "$status_out" | sed -n 's/^missionpack_ready=//p')" "1"
is "status includes baseq3_paks=9" "$(print -r -- "$status_out" | sed -n 's/^baseq3_paks=//p')" "9"

is "config discovery: home_config_present is no initially" "$(value home_config_present)" "no"
is "config discovery: detected_config_dir finds manual_dir/baseq3" "$(value detected_config_dir)" "$manual_dir/baseq3"
is "config discovery: detected_config_count is 2" "$(value detected_config_count)" "2"
cat >"$manual_dir/baseq3/q3config.cfg" <<'CFG'
seta name "Q3RealPlayer"
seta sensitivity "2.4"
seta cg_fov "115"
seta cl_renderer "opengl1"
seta r_glDriver "opengl32"
seta r_lastValidRenderer "Apple M5"
bind SPACE "+moveup"
CFG
fi

mkdir -p "$box/no-runtimes"
for t in perl python3 python; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/runtime.calls" >"$box/no-runtimes/$t"
  chmod +x "$box/no-runtimes/$t"
done
if (( portable )); then
imp_cfg=$(PATH="$box/no-runtimes:$PATH" q import-config)
ok "import-config copies q3config.cfg and autoexec.cfg without python/perl" eval '
  has "$imp_cfg" "imported 2 config file(s) from $manual_dir/baseq3" &&
  grep -qF "seta sensitivity \"2.4\"" "$q3home/baseq3/q3config.cfg" &&
  grep -qF "bind SPACE \"+moveup\"" "$q3home/baseq3/q3config.cfg" &&
  cmp -s "$manual_dir/baseq3/autoexec.cfg" "$q3home/baseq3/autoexec.cfg"'
ok "import-config stripped stale opengl1/r_glDriver lines and never copied q3key" eval '
  ! grep -qE "^seta (cl_renderer|r_glDriver|r_lastValidRenderer) " "$q3home/baseq3/q3config.cfg" &&
  [[ ! -e "$q3home/baseq3/q3key" ]]'
ok "second import-config backs up existing q3config.cfg to q3config.cfg.bak before overwriting" eval '
  printf "seta name \"OldBackupTarget\"\n" >"$q3home/baseq3/q3config.cfg" &&
  q import-config "$manual_dir/baseq3" >/dev/null &&
  grep -qF "OldBackupTarget" "$q3home/baseq3/q3config.cfg.bak" &&
  grep -qF "seta sensitivity \"2.4\"" "$q3home/baseq3/q3config.cfg"'
is "after import-config: home_config_present=yes and imported_config_from recorded" "$(value home_config_present)|$(value imported_config_from)" "yes|$manual_dir/baseq3"
ok "import-config refuses while quake3e is running" eval '
  out=$(Q3N_HOME="$q3home" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    q3_running() { return 0; }
    eval \"\$(sed -n \"/^import_config()/,/^}/p\" \"$here/q3-native.zsh\")\"
    import_config \"$manual_dir/baseq3\"
  " 2>&1 || true)
  has "$out" "Quake III Arena is running"'

cat >"$q3home/baseq3/q3config.cfg" <<'CFG'
bind w "+forward"
bind MOUSE1 "+attack"
bind SPACE "+moveup"
seta name "CustomPlayer"
seta sensitivity "3.15"
seta s_volume "0.4"
seta cg_fov "115"
seta cg_trueLightning "0"
seta cg_enemyModel "keel/pm"
seta cg_enemyColors "4444"
seta cg_forceColors "0"
seta cg_teamRails "0"
seta model "sarge"
seta headmodel "sarge"
seta r_picmip "5"
seta r_vertexlight "1"
seta r_fastsky "1"
seta r_overBrightBits "0"
seta r_ext_multisample "0"
seta cl_renderer "opengl1"
seta r_glDriver "opengl32"
seta custom_user_cvar "keepme"
CFG
rm -f "$q3home/baseq3/q3config.cfg.bak"
is "before apply-defaults: pro_defaults_applied is empty" "$(value pro_defaults_applied)" ""
ok "apply-defaults updates baseq3/q3config.cfg with Starter Config, crisp graphics, backs up .bak, and preserves player model/binds/sensitivity/name (zero perl/python)" eval '
  out=$(PATH="$box/no-runtimes:$PATH" q apply-defaults) &&
  has "$out" "applied Starter Config" &&
  [[ -f "$q3home/baseq3/q3config.cfg.bak" ]] &&
  grep -qF '\''seta cg_enemyModel "keel/pm"'\'' "$q3home/baseq3/q3config.cfg.bak" &&
  grep -qF '\''bind w "+forward"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''bind MOUSE1 "+attack"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''bind SPACE "+moveup"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta name "CustomPlayer"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta sensitivity "3.15"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta s_volume "0.4"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta custom_user_cvar "keepme"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta model "sarge"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta headmodel "sarge"'\'' "$q3home/baseq3/q3config.cfg" &&
  ! grep -qF '\''seta model "tankjr"'\'' "$q3home/baseq3/q3config.cfg" &&
  ! grep -qF '\''seta headmodel "tankjr"'\'' "$q3home/baseq3/q3config.cfg" &&
  ! grep -qF '\''seta cg_forceModel "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  ! grep -qF '\''r_enablePostProcess'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_trueLightning "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_enemyColors "iiiii"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_forceColors "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_teamRails "2"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta rate "25000"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta snaps "40"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cl_maxpackets "125"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_predictItems "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_smoothClients "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_bobup "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_bobpitch "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_bobroll "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_runpitch "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_runroll "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_drawTimer "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_crosshairHealth "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_crosshairSize "20"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_picmip "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_vertexLight "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  ! grep -qiF '\''seta r_vertexlight "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_fastsky "0"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_overBrightBits "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_ext_multisample "4"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_textureMode "GL_LINEAR_MIPMAP_LINEAR"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_ext_max_anisotropy "16"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_fovAspectAdjust "1"'\'' "$q3home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_fov "110"'\'' "$q3home/baseq3/q3config.cfg"'

ok "second apply-defaults preserves original baseq3/q3config.cfg.bak" eval '
  PATH="$box/no-runtimes:$PATH" q apply-defaults >/dev/null &&
  grep -qF '\''seta cg_enemyModel "keel/pm"'\'' "$q3home/baseq3/q3config.cfg.bak"'
is "after apply-defaults: pro_defaults_applied=1" "$(value pro_defaults_applied)" "1"

cat >"$q3home/osp/q3config.cfg" <<'OSPCFG'
bind w "+back"
bind F5 "ready"
seta sensitivity "1.0"
seta cg_enemyModel "sarge"
seta ch_file "myosphud"
seta cf_AmmoStatusbar "8x8"
seta cg_hud "1"
OSPCFG
mkdir -p "$q3home/cpma/hud"
print -r -- '!DEFAULT {}' >"$q3home/cpma/hud/q3mac4k.cfg"
rm -f "$q3home/cpma/q3config.cfg" "$q3home/cpma/q3config.cfg.bak" "$q3home/osp/q3config.cfg.bak"
ok "sync-config syncs binds and core cvars to all mods, backs up existing mod cfg, preserves mod cvars, and seeds cpma ch_file q3mac4k (zero perl/python)" eval '
  out=$(PATH="$box/no-runtimes:$PATH" q sync-config) &&
  has "$out" "synced config to 9 mod(s):" &&
  [[ -f "$q3home/osp/q3config.cfg.bak" ]] &&
  grep -qF '\''seta cg_enemyModel "sarge"'\'' "$q3home/osp/q3config.cfg.bak" &&
  grep -qF '\''bind w "+forward"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''bind F5 "ready"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''bind SPACE "+moveup"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta sensitivity "3.15"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_fov "110"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_enemyColors "iiiii"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_forceColors "1"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_teamRails "2"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta model "sarge"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta headmodel "sarge"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta r_picmip "0"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta r_vertexLight "0"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta r_fastsky "0"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta r_overBrightBits "1"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta r_ext_multisample "4"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_trueLightning "1"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta ch_file "myosphud"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cf_AmmoStatusbar "8x8"'\'' "$q3home/osp/q3config.cfg" &&
  grep -qF '\''seta cg_hud "1"'\'' "$q3home/osp/q3config.cfg" &&
  ! grep -qE '\''^seta (cl_renderer|r_glDriver|custom_user_cvar) '\'' "$q3home/osp/q3config.cfg" &&
  [[ -f "$q3home/cpma/q3config.cfg" && ! -f "$q3home/cpma/q3config.cfg.bak" ]] &&
  grep -qF '\''bind w "+forward"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_enemyColors "iiiii"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_forceColors "1"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_teamRails "2"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_fov "110"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta ch_file "q3mac4k"'\'' "$q3home/cpma/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/defrag/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/missionpack/q3config.cfg" &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$q3home/urban_terror/q3config.cfg"'

ok "second sync-config preserves original osp/q3config.cfg.bak" eval '
  PATH="$box/no-runtimes:$PATH" q sync-config >/dev/null &&
  grep -qF '\''seta cg_enemyModel "sarge"'\'' "$q3home/osp/q3config.cfg.bak" &&
  grep -qF '\''bind w "+back"'\'' "$q3home/osp/q3config.cfg.bak"'

sync_home="$box/masters-sync-home"
sized_zip "$sync_home/osp/z-osp-extra.pk3" 256
sized_zip "$sync_home/cpma/z-cpma-pak153.pk3" 256
mkdir -p "$sync_home/baseq3"
cat >"$box/masters.cfg" <<'MASTERSCFG'
seta sv_master1 "master.quake3arena.com:27950"
seta sv_master2 "master.ioquake3.org:27950"
seta sv_master3 ""
MASTERSCFG
{
  print -r -- 'bind w "+back"'
  print -r -- 'seta sensitivity "1.0"'
  cat "$box/masters.cfg"
} >"$box/osp-masters.cfg"
for base_kind in empty masters-only; do
  : >"$sync_home/baseq3/q3config.cfg"
  [[ "$base_kind" == empty ]] || cp "$box/masters.cfg" "$sync_home/baseq3/q3config.cfg"
  cp "$box/osp-masters.cfg" "$sync_home/osp/q3config.cfg"
  ok "sync-config with $base_kind baseq3/q3config.cfg leaves existing and absent mod configs untouched" eval '
    out=$(Q3N_HOME="$sync_home" PATH="$box/no-runtimes:$PATH" q sync-config) &&
    has "$out" "nothing to sync" &&
    ! has "$out" "synced config to" &&
    cmp -s "$box/osp-masters.cfg" "$sync_home/osp/q3config.cfg" &&
    [[ "$(cd "$sync_home" && find . -type f ! -name "*.pk3" | LC_ALL=C sort | tr "\n" "|")" == "./baseq3/q3config.cfg|./osp/q3config.cfg|" ]]'
  rm -f "$sync_home"/*/q3config.cfg(N) "$sync_home"/*/q3config.cfg.bak(N)
done
{
  print -r -- 'bind w "+forward"'
  print -r -- 'seta sensitivity "3.15"'
  print -r -- 'seta sv_master1 "base.example:27950"'
} >"$sync_home/baseq3/q3config.cfg"
cp "$box/osp-masters.cfg" "$sync_home/osp/q3config.cfg"
ok "sync-config keeps custom sv_master lines in mod configs and never copies them from baseq3" eval '
  out=$(Q3N_HOME="$sync_home" PATH="$box/no-runtimes:$PATH" q sync-config) &&
  has "$out" "synced config to" &&
  cmp -s "$box/osp-masters.cfg" "$sync_home/osp/q3config.cfg.bak" &&
  grep -qxF '\''bind w "+forward"'\'' "$sync_home/osp/q3config.cfg" &&
  grep -qxF '\''seta sensitivity "3.15"'\'' "$sync_home/osp/q3config.cfg" &&
  grep "^seta sv_master" "$sync_home/osp/q3config.cfg" | cmp -s - "$box/masters.cfg" &&
  grep -qxF '\''bind w "+forward"'\'' "$sync_home/cpma/q3config.cfg" &&
  ! grep -q "sv_master" "$sync_home/cpma/q3config.cfg"'

ok "apply-defaults creates baseq3/q3config.cfg cleanly when absent" eval '
  fresh_home="$box/fresh-defaults-home"
  Q3N_HOME="$fresh_home" PATH="$box/no-runtimes:$PATH" q apply-defaults >/dev/null &&
  [[ -f "$fresh_home/baseq3/q3config.cfg" && ! -f "$fresh_home/baseq3/q3config.cfg.bak" ]] &&
  grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_enemyColors "iiiii"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_forceColors "1"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_teamRails "2"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_picmip "0"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_vertexLight "0"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_fastsky "0"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_overBrightBits "1"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta r_ext_multisample "4"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  grep -qF '\''seta cg_fov "110"'\'' "$fresh_home/baseq3/q3config.cfg" &&
  ! grep -qE '\''^seta (model|headmodel|cg_forceModel) '\'' "$fresh_home/baseq3/q3config.cfg"'

ok "apply-defaults and sync-config refuse while quake3e is running or busy lock is held" eval '
  out1=$(Q3N_HOME="$q3home" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    q3_running() { return 0; }
    busy_now() { :; }
    eval \"\$(sed -n \"/^cmd_apply_defaults()/,/^}/p\" \"$here/q3-native.zsh\")\"
    cmd_apply_defaults
  " 2>&1 || true)
  out2=$(Q3N_HOME="$q3home" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    q3_running() { return 0; }
    busy_now() { :; }
    eval \"\$(sed -n \"/^cmd_sync_config()/,/^}/p\" \"$here/q3-native.zsh\")\"
    cmd_sync_config
  " 2>&1 || true)
  print -r -- "use-depot $$" >"$store/busy"
  out3=$(q apply-defaults 2>&1 || true)
  out4=$(q sync-config 2>&1 || true)
  rm -f "$store/busy"
  has "$out1" "Quake III Arena is running" &&
  has "$out2" "Quake III Arena is running" &&
  has "$out3" "still running" &&
  has "$out4" "still running"'

q import-config "$manual_dir/baseq3" >/dev/null

is "prefs defaults in status" "$(q status | sed -n 's/^pref_//p' | tr '\n' '|')" "fps=125|metal_hud=0|skip_launcher=0|debug_logging=0|mod=baseq3|"
ok "set-fps, set-hud, set-skip-launcher, set-debug-logging, set-mod persist cleanly (zero perl/python)" eval '
  PATH="$box/no-runtimes:$PATH" q set-fps 0 &&
  PATH="$box/no-runtimes:$PATH" q set-hud 1 &&
  PATH="$box/no-runtimes:$PATH" q set-skip-launcher 1 &&
  PATH="$box/no-runtimes:$PATH" q set-debug-logging 1 &&
  PATH="$box/no-runtimes:$PATH" q set-mod cpma'
is "prefs get reflects updated settings" "$(PATH="$box/no-runtimes:$PATH" q prefs get | tr '\n' '|')" "fps=0|metal_hud=1|skip_launcher=1|debug_logging=1|mod=cpma|"
ok "set-fps 125 is accepted" q set-fps 125
is "prefs get fps is 125" "$(q prefs get fps)" "125"
ok "set-fps rejects 250 and invalid values without modifying prefs.conf" eval '! q set-fps 250 && ! q set-fps 60 && [[ "$(q prefs get fps)" == "125" ]]'
ok "legacy fps=250 on disk migrates cleanly to 125 in prefs get, source, and status" eval '
  printf "fps=250\nmetal_hud=1\nskip_launcher=1\ndebug_logging=1\nmod=cpma\n" >"$q3n/prefs.conf" &&
  [[ "$(PATH="$box/no-runtimes:$PATH" q prefs get fps)" == "125" ]] &&
  [[ "$(value pref_fps)" == "125" ]] &&
  [[ "$(q status | sed -n "s/^pref_fps=//p")" == "125" ]]'
ok "set-mod rejects path traversal and leading dash without modifying prefs.conf" eval '! q set-mod "../etc" && ! q set-mod "-evil" && [[ "$(q prefs get mod)" == "cpma" ]]'
ok "set-hud rejects invalid value without modifying prefs.conf" eval '! q set-hud yes && [[ "$(q prefs get metal_hud)" == "1" ]]'

ok "batch prefs set updates all five launcher preferences atomically (zero perl/python)" eval '
  PATH="$box/no-runtimes:$PATH" q prefs set fps=0 metal_hud=1 skip_launcher=1 debug_logging=1 mod=missionpack &&
  [[ "$(PATH="$box/no-runtimes:$PATH" q prefs get skip_launcher)" == "1" ]] &&
  [[ "$(PATH="$box/no-runtimes:$PATH" q prefs get | tr "\n" "|")" == "fps=0|metal_hud=1|skip_launcher=1|debug_logging=1|mod=missionpack|" ]]'
ok "batch prefs set rejects fps=250 and partial invalid batch without modifying prefs.conf" eval '
  ! q prefs set fps=250 &&
  ! q prefs set fps=125 mod=../evil &&
  [[ "$(q prefs get fps)" == "0" && "$(q prefs get mod)" == "missionpack" ]]'

source_out=$(q source)
ok "source emits every backend contract key consumed by Q3NativeOnboardingModel and Q3NativeFastPath" eval '
  for k in ready source baseq3_ready baseq3_paks missionpack_ready missionpack_paks in_use_path in_use_label \
           depot depot_dir depot_paks depot_bytes depot_copied depot_message \
           steam steam_dir steam_paks steam_copied steam_message \
           ta_depot ta_depot_dir ta_depot_paks ta_steam ta_steam_dir ta_steam_paks \
           folder folder_state folder_message folder_paks folder_missionpack \
           import_bytes import_total home_dir mods_dir mod_selected mods_count mods_ids mods_list \
           mod_catalog mod_catalog_installed mod_catalog_available \
           home_config_present home_config_dir detected_config_dir detected_config_label detected_config_count imported_config_from pro_defaults_applied \
           pref_fps pref_metal_hud pref_skip_launcher pref_debug_logging pref_mod busy; do
    print -r -- "$source_out" | grep -q "^${k}=" || return 1
  done'

q set-fps 125 >/dev/null
q set-hud 0 >/dev/null
q set-debug-logging 0 >/dev/null
q set-mod baseq3 >/dev/null
rm -rf "$QL_WORK/logs"
ok "launch with default baseq3 settings runs stand-in cleanly" eval 'Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" q launch'
lout=$(cat "$QL_WORK/logs/q3-native.log" 2>/dev/null)
ok "launch default: passes +set com_maxfps 125, cl_renderer metal, r_fullscreen 1, r_mode -2" eval '
  line "$lout" "cvar:com_maxfps=125" &&
  line "$lout" "cvar:cl_renderer=metal" &&
  line "$lout" "cvar:r_fullscreen=1" &&
  line "$lout" "cvar:r_mode=-2" &&
  line "$lout" "cvar:fs_basepath=$store/imported" &&
  line "$lout" "cvar:fs_homepath=$q3home"'
ok "launch default: omits fs_game, MTL_HUD_ENABLED, Q3M_DEBUG, and logfile" eval '
  ! grep -q "^cvar:fs_game=" "$QL_WORK/logs/q3-native.log" &&
  line "$lout" "MTL_HUD_ENABLED=" &&
  line "$lout" "Q3M_DEBUG=" &&
  ! grep -q "^cvar:logfile=" "$QL_WORK/logs/q3-native.log"'

q set-fps 0 >/dev/null
q set-hud 1 >/dev/null
q set-debug-logging 1 >/dev/null
q set-mod missionpack >/dev/null
ok "run alias with Team Arena + HUD + Debug Logging runs stand-in cleanly" eval 'Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" q run +connect 192.0.2.1:27960'
lout2=$(cat "$QL_WORK/logs/q3-native.log" 2>/dev/null)
ok "run Team Arena: passes +set com_maxfps 0, +set fs_game missionpack, +set logfile 2, MTL_HUD_ENABLED=1, Q3M_DEBUG=1" eval '
  line "$lout2" "cvar:com_maxfps=0" &&
  line "$lout2" "cvar:fs_game=missionpack" &&
  line "$lout2" "cvar:logfile=2" &&
  line "$lout2" "MTL_HUD_ENABLED=1" &&
  line "$lout2" "Q3M_DEBUG=1" &&
  line "$lout2" "arg=+connect" &&
  line "$lout2" "arg=192.0.2.1:27960"'
ok "run rotated previous q3-native.log to q3-native.log.1" test -s "$QL_WORK/logs/q3-native.log.1"

ok "launch --fps 125 --mod cpma overrides persisted settings cleanly" eval 'Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" q launch --fps 125 --mod cpma'
lout3=$(cat "$QL_WORK/logs/q3-native.log" 2>/dev/null)
ok "launch --fps 125 --mod cpma passed com_maxfps 125 and fs_game cpma" eval '
  line "$lout3" "cvar:com_maxfps=125" &&
  line "$lout3" "cvar:fs_game=cpma"'

ok "launch never overwrites imported q3config.cfg or autoexec.cfg and keeps baseq3 strictly pure (sv_pure 1)" eval '
  grep -qF "seta cg_fov \"115\"" "$q3home/baseq3/q3config.cfg" &&
  grep -qF "seta sensitivity \"2.4\"" "$q3home/baseq3/q3config.cfg" &&
  cmp -s "$manual_dir/baseq3/autoexec.cfg" "$q3home/baseq3/autoexec.cfg" &&
  [[ "$(ls -1 "$store/imported/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3,pak1.pk3,pak2.pk3,pak3.pk3,pak4.pk3,pak5.pk3,pak6.pk3,pak7.pk3,pak8.pk3," ]]'

built_plat=$([[ "$(uname -s)" == Darwin ]] && print darwin || print linux)
built_bin="$repo/work/q3-native/build/release-${built_plat}-${arch}/$EXE"
built_fix="$repo/work/q3-native/fixture/q3m_fixture/z_q3m.pk3"
if [[ -x "$built_bin" && -f "$built_fix" ]]; then
  seed_home="$box/seed-first-run"
  mkdir -p "$seed_home/q3m_fixture"
  seed_env=(Q3M_OFFSCREEN=1 SDL_VIDEODRIVER=dummy SDL_AUDIODRIVER=dummy)
  if [[ "$built_plat" == darwin ]]; then
    seed_env+=(Q3M_METALLIB="$repo/work/q3-native/build/release-darwin-${arch}/q3mtl.metallib")
  else
    seed_env+=(Q3M_BACKEND=null)
  fi
  ok "first-run engine launch seeds competitive defaults without touching baseq3 purity" eval '
    env "${seed_env[@]}" "$built_bin" \
      +set fs_basepath "$repo/work/q3-native/fixture" \
      +set fs_homepath "$seed_home" \
      +set fs_basegame q3m_fixture \
      +set net_enabled 0 +set sv_pure 0 +wait 5 +quit >/dev/null 2>&1 &&
    [[ -f "$seed_home/q3m_fixture/q3config.cfg" ]] &&
    grep -qF '\''seta ui_cdkeychecked "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta r_fovAspectAdjust "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta r_picmip "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta r_vertexLight "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta r_textureMode "GL_LINEAR_MIPMAP_LINEAR"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta com_hunkMegs "256"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_fov "110"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_trueLightning "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_enemyModel "tankjr/pm"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_enemyColors "iiiii"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_forceColors "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_teamRails "2"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    ! grep -qF '\''seta model "tankjr"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    ! grep -qF '\''seta headmodel "tankjr"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    ! grep -qF '\''seta cg_forceModel "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta rate "25000"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta snaps "40"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cl_maxpackets "125"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cl_timeNudge "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_smoothClients "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_predictItems "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_bobup "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_bobpitch "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_bobroll "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_runpitch "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_runroll "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_drawTimer "1"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_crosshairHealth "0"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_crosshairSize "20"'\'' "$seed_home/q3m_fixture/q3config.cfg" &&
    [[ -z "$(find "$seed_home" -name "*.pk3")" ]]'

  keep_home="$box/seed-existing"
  mkdir -p "$keep_home/q3m_fixture"
  cat >"$keep_home/q3m_fixture/q3config.cfg" <<'CFG'
seta cg_fov "115"
seta cg_trueLightning "0"
seta cg_forceModel "0"
seta cg_enemyModel "keel/pm"
seta cg_enemyColors "4444"
seta cg_forceColors "0"
seta cg_teamRails "0"
seta model "sarge"
seta headmodel "sarge"
seta cg_predictItems "1"
seta cg_smoothClients "1"
seta cg_bobpitch "0.002"
seta cg_drawTimer "0"
seta cg_crosshairSize "28"
CFG
  ok "engine launch preserves existing q3config.cfg without overwriting user values" eval '
    env "${seed_env[@]}" "$built_bin" \
      +set fs_basepath "$repo/work/q3-native/fixture" \
      +set fs_homepath "$keep_home" \
      +set fs_basegame q3m_fixture \
      +set net_enabled 0 +set sv_pure 0 +wait 5 +quit >/dev/null 2>&1 &&
    grep -qF '\''seta cg_fov "115"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta r_fovAspectAdjust "1"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_trueLightning "0"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_forceModel "0"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_enemyModel "keel/pm"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_enemyColors "4444"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_forceColors "0"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_teamRails "0"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_predictItems "1"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_smoothClients "1"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_bobpitch "0.002"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_drawTimer "0"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    grep -qF '\''seta cg_crosshairSize "28"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    ! grep -qF '\''seta model "tankjr"'\'' "$keep_home/q3m_fixture/q3config.cfg" &&
    ! grep -qF '\''seta headmodel "tankjr"'\'' "$keep_home/q3m_fixture/q3config.cfg"'
else
  print -r -- "skip first-run/existing-config live-engine checks (built binary or fixture not present)"
fi

ok "launch refuses uninstalled mod cleanly" eval '! Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" q launch --mod no_such_mod'
fi

ship="$box/ship/Quake3Native.app"
ok "shared bundle-conf succeeds" eval 'Q3N_BUNDLE=shared Q3N_APP="$ship" q bundle-conf'
sconf="$ship/Contents/Resources/launcher.conf"
splist="$ship/Contents/Info.plist"
ok "shared bundle: zero build-host paths in launcher.conf and Info.plist" eval '! grep -q -F -e "$box" -e "$repo" -e "$HOME" "$sconf" "$splist"'
ok "shared bundle: defaults use shared Quakes on Mac + ~/Library/Application Support/Quake3 paths under \${HOME}" eval '
  grep -q -F -x "env Q3N_WORK=\${HOME}/Library/Application Support/Quakes on Mac/games/quake3" "$sconf" &&
  grep -q -F -x "env QL_WORK=\${HOME}/Library/Application Support/Quakes on Mac" "$sconf" &&
  grep -q -F -x "env QOM_LOGS=\${HOME}/Library/Logs/Quakes on Mac" "$sconf" &&
  grep -q -F -x "env Q3N_STORE=\${Q3N_WORK}/data" "$sconf" &&
  grep -q -F -x "env Q3N_HOME=\${HOME}/Library/Application Support/Quake3" "$sconf"'
install_standin "$ship"

fake="$box/shared user"
slib="$fake/Library/Application Support/Quakes on Mac/games/quake3"
slog="$fake/Library/Logs/Quakes on Mac/q3-native.log"
make_baseq3_paks "$slib/data/depot/baseq3" 8
ln -s "$slib/data/depot" "$slib/data/current"
mv "$box/ship" "$box/moved ship"
moved="$box/moved ship/Quake3Native.app"
env -i PATH="$PATH" HOME="$fake" APPLAUNCHER_NO_ALERT=1 "$moved/Contents/MacOS/launch" >/dev/null 2>&1
sout=$(cat "$slog" 2>/dev/null)
ok "relocated shared bundle: fs_basepath, fs_homepath, cl_renderer, com_maxfps, and APPLAUNCHER_FOLDER resolve" eval '
  line "$sout" "cvar:fs_basepath=$slib/data/current" &&
  line "$sout" "cvar:fs_homepath=$fake/Library/Application Support/Quake3" &&
  line "$sout" "cvar:cl_renderer=metal" &&
  line "$sout" "cvar:com_maxfps=125" &&
  line "$sout" "FOLDER=$moved/Contents/MacOS"'

fs="$box/firststart build"
mkdir -p "$fs/Resources/Fonts" "$fs/Resources/Art"
print x >"$fs/Resources/Fonts/BarlowCondensed.ttf"
print x >"$fs/Resources/Art/q3-background.jpg"
print x >"$fs/Resources/Art/q3-logo.png"
print x >"$fs/Resources/Art/q3-steam-logo.png"
print x >"$fs/Resources/Art/q3-steam-library-hero.jpg"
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
  print -r -- "window: before ready=$("$script" source | sed -n 's/^ready=//p') store=$Q3N_STORE"
} >>"$WINDOW_SAYS"
if [[ -n "${STANDIN_IMPORT:-}" ]]; then
  "$script" use folder "$STANDIN_IMPORT" >/dev/null 2>&1 || { print -r -- "window: import failed" >>"$WINDOW_SAYS"; exit 1; }
  print -r -- "window: after ready=$("$script" source | sed -n 's/^ready=//p') source=$("$script" source | sed -n 's/^source=//p')" >>"$WINDOW_SAYS"
  APPLAUNCHER_PLAY=1 exec "$APPLAUNCHER_EXECUTABLE" "$@"
fi
if [[ -n "${STANDIN_PLAY:-}" ]]; then
  APPLAUNCHER_PLAY=1 MTL_HUD_ENABLED="${STANDIN_HUD:-}" Q3N_FPS="${STANDIN_FPS:-125}" Q3N_FPS_IN_ARGS="${STANDIN_FPS_IN_ARGS:-}" Q3N_LAUNCH_ARGS="${STANDIN_LAUNCH_ARGS:-}" Q3M_DEBUG="${STANDIN_DEBUG:-}" Q3M_STATS="${STANDIN_STATS:-}" exec "$APPLAUNCHER_EXECUTABLE" "$@"
fi
exit 0
WINDOW
chmod +x "$fs/FirstStart"

ok "bundle-window refuses when Q3N_FIRSTSTART=0 and creates nothing" eval '! Q3N_FIRSTSTART=0 q bundle-window "$box/no-win.app" && [[ ! -e "$box/no-win.app" ]]'
bw="$box/bw-only/Quake3Native.app"
ok "bundle-window stages FirstStart, q3-background.jpg + q3-logo.png Art only, first-start.conf, and q3-native.zsh + common.zsh" eval '
  Q3N_FIRSTSTART="$fs" q bundle-window "$bw" &&
  [[ -x "$bw/Contents/MacOS/FirstStart" &&
     "$(ls -1 "$bw/Contents/Resources/Art" | LC_ALL=C sort | tr "\n" ",")" == "q3-background.jpg,q3-logo.png," &&
     "$(tr "\n" "|" <"$bw/Contents/Resources/first-start.conf")" == "game=quake3|script=scripts/q3-native.zsh|" &&
     "$(ls -1 "$bw/Contents/Resources/scripts" | LC_ALL=C sort | tr "\n" ",")" == "common.zsh,q3-native.zsh," ]]'

pk="$box/pack/Quake3Native.app"
ok "pack bundle-conf omits FirstStart, scripts, and Sparkle" eval '
  env -u Q3N_BUNDLE_ID Q3N_BUNDLE=pack Q3N_FIRSTSTART="$fs" Q3N_FEED_URL=https://example.invalid/appcast.xml Q3N_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== Q3N_APP="$pk" "$here/q3-native.zsh" bundle-conf &&
  [[ "$(pl CFBundleIdentifier "$pk/Contents/Info.plist")" == "cz.jandrly.quakeonmac.quake3.pack" &&
     "$(pl LSMinimumSystemVersion "$pk/Contents/Info.plist")" == "15.0" &&
     ! -e "$pk/Contents/MacOS/FirstStart" && ! -e "$pk/Contents/Resources/scripts" ]] &&
  ! grep -q "SUFeedURL" "$pk/Contents/Info.plist"'

A="$box/the app/Quake III Native.app"
ac="$A/Contents"
appq() { env -u Q3N_BUNDLE_ID -u Q3N_BUNDLE_NAME Q3N_BUNDLE=app Q3N_FIRSTSTART="$fs" "$@" "$here/q3-native.zsh" bundle-conf; }
ok "standalone app bundle with Sparkle feed succeeds" appq Q3N_APP="$A" Q3N_APP_VERSION=0.2.0 \
  Q3N_FEED_URL=https://example.invalid/releases/latest/download/appcast.xml \
  Q3N_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA==
is "app CFBundleName, CFBundleDisplayName, and CFBundleIdentifier" "$(pl CFBundleName "$ac/Info.plist")|$(pl CFBundleDisplayName "$ac/Info.plist")|$(pl CFBundleIdentifier "$ac/Info.plist")" "Quake III Native|Quake III Native|cz.jandrly.quake3onmac"
is "app version and LSMinimumSystemVersion" "$(pl CFBundleShortVersionString "$ac/Info.plist") $(pl LSMinimumSystemVersion "$ac/Info.plist")" "0.2.0 15.0"
ok "app Sparkle Info.plist and launcher.conf directives are properly configured" eval '
  grep -q "<key>SUFeedURL</key><string>https://example.invalid/releases/latest/download/appcast.xml</string>" "$ac/Info.plist" &&
  grep -q "<key>SUEnableAutomaticChecks</key><false/>" "$ac/Info.plist" &&
  grep -q "<key>SUVerifyUpdateBeforeExtraction</key><true/>" "$ac/Info.plist" &&
  grep -q -F -x "env QOM_UPDATE_AVAILABLE=\${HOME}/Library/Caches/Quakes on Mac/updates/quake3-native.available" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "window-if \${QOM_UPDATE_AVAILABLE}" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "daily \${HOME}/Library/Caches/Quakes on Mac/updates/quake3-native.checked|FirstStart --check-updates" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/q3-native.zsh|daily-check|\${HOME}/Library/Caches/Quakes on Mac/updates/quake3-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart" "$ac/Resources/launcher.conf"'
ok "app rejects bad version, http feed URL, missing key, and feed without FirstStart" eval '
  ! appq Q3N_APP="$box/bad/Bad.app" Q3N_APP_VERSION=bad &&
  ! appq Q3N_APP="$box/bad/Bad.app" Q3N_FEED_URL=https://example.invalid/appcast.xml &&
  ! appq Q3N_APP="$box/bad/Bad.app" Q3N_FEED_URL=http://example.invalid/appcast.xml Q3N_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== &&
  ! Q3N_BUNDLE=shared Q3N_FIRSTSTART=0 Q3N_APP="$box/bad/NoFS.app" Q3N_FEED_URL=https://example.invalid/appcast.xml Q3N_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== q bundle-conf'

install_standin "$A"
first_home="$box/first home"
flib="$first_home/Library/Application Support/Quakes on Mac/games/quake3"
flog="$first_home/Library/Logs/Quakes on Mac/q3-native.log"
mkdir -p "$first_home"
wsays="$box/window.says"
: >"$wsays"
arun() { env -i PATH="$PATH" HOME="$first_home" APPLAUNCHER_NO_ALERT=1 WINDOW_SAYS="$wsays" "$@" "$ac/MacOS/launch" >/dev/null 2>&1; }
arun "STANDIN_IMPORT=$manual_dir"
is "FirstStart handover imported via bundled q3-native.zsh" "$(sed -n 3p "$wsays")" "window: after ready=1 source=folder"
fout=$(cat "$flog" 2>/dev/null)
ok "FirstStart handover launched game with fs_basepath=store/current and com_maxfps=125" eval '
  line "$fout" "cvar:fs_basepath=$flib/data/current" &&
  line "$fout" "cvar:com_maxfps=125"'
rm -f "$flog"
arun STANDIN_PLAY=1 STANDIN_HUD=1 STANDIN_FPS=0 STANDIN_FPS_IN_ARGS=1 "STANDIN_LAUNCH_ARGS=+set com_maxfps 0 +set fs_game missionpack +set logfile 2" STANDIN_DEBUG=1 STANDIN_STATS=250 APPLAUNCHER_DAILY_NOW=1 STANDIN_UPDATE=0.3.0
upd="$first_home/Library/Caches/Quakes on Mac/updates"
for i in {1..40}; do [[ -f "$upd/quake3-native.available" ]] && break; sleep 0.1; done
fout2=$(cat "$flog" 2>/dev/null)
ok "FirstStart play handover passed HUD, com_maxfps 0, fs_game missionpack, logfile 2, Q3M_DEBUG, Q3M_STATS, and triggered daily check" eval '
  line "$fout2" "MTL_HUD_ENABLED=1" &&
  line "$fout2" "Q3M_DEBUG=1" &&
  line "$fout2" "Q3M_STATS=250" &&
  line "$fout2" "cvar:com_maxfps=0" &&
  [[ "$(grep -c "^cvar:com_maxfps=" "$flog")" == 1 ]] &&
  line "$fout2" "cvar:fs_game=missionpack" &&
  line "$fout2" "cvar:logfile=2" &&
  [[ -f "$upd/quake3-native.checked" && "$(<"$upd/quake3-native.available")" == "0.3.0" ]]'

ok "firststart_dir defaults to app/.build when Q3N_FIRSTSTART is unset and skips when Q3N_FIRSTSTART=0" eval '
  fs_default_root="$box/fs-default-root"
  mkdir -p "$fs_default_root/app/.build"
  printf "#!/bin/sh\nexit 0\n" >"$fs_default_root/app/.build/FirstStart"
  chmod +x "$fs_default_root/app/.build/FirstStart"
  got_fs=$(env -u Q3N_FIRSTSTART ROOT="$fs_default_root" zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^firststart_dir()/,/^}/p" "'"$here"'/q3-native.zsh")"
    firststart_dir
  '\'')
  [[ "$got_fs" == "$fs_default_root/app/.build" ]] &&
  ! Q3N_FIRSTSTART=0 ROOT="$fs_default_root" zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^firststart_dir()/,/^}/p" "'"$here"'/q3-native.zsh")"
    firststart_dir
  '\'' >/dev/null 2>&1'

if (( portable )); then
sandbox="$box/verify"
ln -sfn "$shared" "$box/shared"
mkdir -p "$sandbox"/{scripts/release,app/Resources/Art,q3mtl,release}
cp "$here/q3-native.zsh" "$sandbox/scripts/"
cp "$shared/scripts"/{common,platform}.zsh "$sandbox/scripts/"
cp "$here"/release/{quake3-native.zsh,quake3-native.entitlements.plist} "$sandbox/scripts/release/"
cp "$shared/scripts/sparkle.zsh" "$sandbox/scripts/release/"
cp "$repo/app/Resources/Art/q3-background.jpg" "$repo/app/Resources/Art/q3-logo.png" "$sandbox/app/Resources/Art/"
touch "$sandbox/app/build.zsh"
git -C "$sandbox" init -q
git -C "$sandbox" add .
git -C "$sandbox" -c user.name=test -c user.email=test@example.invalid commit -qm base
scopes() (
  cd "$sandbox" || exit 1
  touch "$1"
  scripts/q3-native.zsh verify --scope auto --base HEAD --dry-run | sed -n '1s/.*scopes: //p'
  rm "$1"
)
is "untracked UI" "$(scopes app/App.swift)" "source bundle ui"
is "renderer" "$(scopes q3mtl/draw.m)" "source engine renderer"
is "release" "$(scopes release/notes)" "source release"
touch "$sandbox/q3mtl/engine.m"
git -C "$sandbox" add q3mtl
is "staged renderer and new UI" "$(scopes app/App.swift)" "source engine renderer bundle ui"

mac_cache() (
  cd "$sandbox" || exit 1
  Q3N_CCACHE=1 MACOSX_DEPLOYMENT_TARGET=$1 Q3N_WORK="$sandbox/out" zsh -c '
    uname() { if [[ "$1" == -s ]]; then print Darwin; else print arm64; fi }
    source scripts/q3-native.zsh status >/dev/null
    commands[ccache]=/usr/bin/true
    enable_ccache
    [[ "$compiler_args" == "CC=ccache ${CC:-cc}" && "$cmake_args" == -DCMAKE_C_COMPILER_LAUNCHER=ccache &&
       "$CCACHE_BASEDIR" == "$Q3N_WORK" ]] || exit 1
    print -r -- "$Q3N_SDL3_PREFIX"
  '
)
ok "Darwin ccache uses the work root and SDL3 varies with deployment target" eval '
  a=$(mac_cache 15.0) && b=$(mac_cache 16.0) && [[ "$a" == */deps/sdl3-* && "$a" != "$b" ]]'

restage() (
  cd "$sandbox" || exit 1
  Q3N_WORK="$sandbox/out" Q3N_BUILD_LOCK="$sandbox/lock" Q3N_APP="$sandbox/Game.app" Q3N_FIRSTSTART="$fs" Q3N_BUNDLE=shared zsh -c '
    uname() { if [[ "$1" == -s ]]; then print Darwin; else print arm64; fi }
    lipo() { print arm64; }
    otool() {
      if [[ "$1" != -l ]]; then print "/usr/lib/libcurl.4.dylib"
      elif [[ "$2" == */launch ]]; then print "minos ${LAUNCH_MINOS:-15.0}"
      else print "minos 15.0"; fi
    }
    nm() { :; }
    strip() { :; }
    plutil() { [[ "$1" != -extract ]] || print 15.0; }
    codesign() { print -r -- "$*" >>signed; }
    cc() { cp "$Q3N_FIRSTSTART/FirstStart" "$Q3N_APP/Contents/MacOS/launch"; print built >>launches; }
    xcrun() { mkdir -p out/build/icon; print icon >out/build/icon/Assets.car; print icon >out/build/icon/AppIcon.icns; }
    source scripts/q3-native.zsh bundle --fast
  '
)
rel="$sandbox/out/build/release-darwin-aarch64"
mkdir -p "$rel" "$sandbox/release/AppIcon.icon"
print icon >"$sandbox/release/AppIcon.icon/icon.json"
cp "$fs/FirstStart" "$rel/quake3e.aarch64"
print MTLB >"$rel/q3mtl.metallib"
ok "missing template builds a signed shared bundle" restage
: >"$sandbox/signed"
print MTLBnew >"$rel/q3mtl.metallib"
ok "fast restage replaces Metal, signs only game and app and verifies" eval '
  restage && [[ "$(<"$sandbox/Game.app/Contents/Resources/q3mtl.metallib")" == MTLBnew &&
    "$(grep -c -- --force "$sandbox/signed")" == 2 && "$(<"$sandbox/launches")" == built ]] &&
  grep -q -- "--options runtime --entitlements .*quake3e.aarch64" "$sandbox/signed" &&
  grep -q -- "--verify --deep --strict .*Game.app" "$sandbox/signed"'
ok "fast restage rejects a launcher built for a newer macOS" eval '
  ! out=$(LAUNCH_MINOS=27.0 restage 2>&1) && [[ "$out" == *"launch minos 27.0, expected 15.0"* ]]'
touch "$sandbox/Game.app/Contents/MacOS/libglmt.dylib"
ok "fast restage enforces release_check" eval '! restage'
rm "$sandbox/Game.app/Contents/MacOS/libglmt.dylib"
print changed >"$sandbox/app/App.swift"
ok "Swift change rebuilds launcher" eval 'restage && [[ "$(grep -c built "$sandbox/launches")" == 2 ]]'
print changed >>"$sandbox/app/Resources/Art/q3-background.jpg"
ok "Art change invalidates template stamp and rebuilds launcher" eval 'restage && [[ "$(grep -c built "$sandbox/launches")" == 3 ]]'
print changed >>"$sandbox/Game.app/Contents/Resources/launcher.conf"
ok "launcher mismatch falls back" eval 'restage && [[ "$(grep -c built "$sandbox/launches")" == 4 ]]'
fi

sign_log="$box/codesign.calls"
sign_stub="$box/stub-codesign"
mkdir -p "$sign_stub"
printf '#!/bin/sh\necho "$*" >>"%s"\n' "$sign_log" >"$sign_stub/codesign"
chmod +x "$sign_stub/codesign"
ok "sign_item passes --entitlements ONLY for game Mach-O (with_entitlements=1) and zero entitlements for applauncher/bundle" eval '
  PATH="$sign_stub:$PATH" Q3N_SIGN_IDENTITY="-" Q3N_ENTITLEMENTS="$repo/scripts/release/quake3-native.entitlements.plist" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"\$*\"; exit 1; }
    eval \"\$(sed -n \"/^check_sign_prereqs()/,/^}/p\" \"$here/q3-native.zsh\")\"
    eval \"\$(sed -n \"/^sign_item()/,/^}/p\" \"$here/q3-native.zsh\")\"
    sign_item /tmp/quake3e.aarch64 1
    sign_item /tmp/launch 0
    sign_item /tmp/Quake3Native.app 0
  " &&
  [[ "$(sed -n 1p "$sign_log")" == *"--entitlements $repo/scripts/release/quake3-native.entitlements.plist /tmp/quake3e.aarch64" ]] &&
  [[ "$(sed -n 2p "$sign_log")" != *"--entitlements"* ]] &&
  [[ "$(sed -n 3p "$sign_log")" != *"--entitlements"* ]]'

ok "source, status, check folder, use, import, mods, prefs run with zero perl/python" eval '
  PATH="$box/no-runtimes:$PATH" q source >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q status >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q mods >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q check folder "$manual_dir" >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q use folder "$manual_dir" >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q import >/dev/null'
ok "nothing invoked perl or python so far" test ! -e "$box/runtime.calls"

cl_box="$box/collect sandbox"
cl_logs="$cl_box/logs"
cl_home="$cl_box/home"
cl_work="$cl_box/work"
cl_diag="$cl_box/diag"
cl_dest="$cl_box/desktop out"
cl_app="$cl_box/Quake III Native.app"
mkdir -p "$cl_logs" "$cl_home/baseq3" "$cl_home/cpma" "$cl_work/data" "$cl_diag" "$cl_app/Contents/Resources" "$cl_app/Contents/MacOS"
print -r -- "Quake3e 93a40f91, SDL3 fa2c02bb, q3mtl test123" >"$cl_app/Contents/Resources/VERSION"
cat >"$cl_app/Contents/Info.plist" <<'PLIST'
<dict>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1.0.0</string>
</dict>
PLIST
printf 'fps=250\nmetal_hud=1\ndebug_logging=1\nmod=cpma\n' >"$cl_work/prefs.conf"
printf 'source=depot\nsource_path=%s/Library/Application Support/Steam/depot\nsource_label=Steam (macOS)\n' "$HOME" >"$cl_work/data/source.conf"
sized_zip "$cl_home/cpma/z-cpma.pk3" 256

fake_user="aliceplayer"
fake_home_path="/home/""$fake_user""/q3"
fake_mac_path="/Users/""$fake_user""/game"
fake_mac_esc='\/Users\/'"$fake_user"'\/Applications\/Quake3Native.app\/Contents\/MacOS\/quake3e.aarch64'
fake_steam64="7656119""8012345678"
fake_q3key="Q3KY9988WXYZ7766"
fake_q3key_dash="Q3KY-9988-WXYZ-7766"
printf '%s\n' "$fake_q3key" >"$cl_home/baseq3/q3key"

cat >"$cl_logs/q3-native.log" <<EOF
=== 2026-12-10 00:10:00 $HOME/Quake3Native.app/Contents/MacOS/quake3e.aarch64 +connect 203.0.113.42:27960
user=$fake_mac_path linux=$fake_home_path $fake_user Alice Quake host=alices-studio.local
steam=$fake_steam64 steam3=[U:1:123456] email=alice@example.org ipv6=[2001:db8::42]:27960 IPv6:2001:db8::99
cdkey_raw=$fake_q3key cdkey_dash=$fake_q3key_dash cl_cdkey="OTHERKEY12345678" seta q3key "INLINEKEY9999"
cl_guid=DEAD1234BEEF5678
userinfo: \name\Bob\cl_guid\0123456789ABCDEF\password\hunter2\rate\25000
^1Fragger99^7 entered the game
^1Fragger99^7: meet me at rail, my discord is fragger#1234
(Fragger99): team chat secret callout
say private lobby chat
^3WARNING: shader missing
loopback=127.0.0.1 version=v1.32.3.4
password=SuperSecret1 token: "TokSecret3"
seta rconPassword "RconSecret2"
Serial Number: C02XYZ123456
q3mtl: init complete device="Apple M5 Max" mode=layer size=3840x2160 metallib=q3mtl.metallib metallib_load_ms=0.41ms metallib_cached=0 depth_storage=memoryless alloc_bytes=104857600 presenter_threads=1 inplace_gamma=1
q3mtl: stats frames=1000 fps=250.0 gpu_avg=0.75ms gpu_p99=1.10ms gpu_worst=1.30ms flip_p50=0.85ms flip_p99=1.20ms shown=1000 dropped=1 late=2 phase=0.10ms/95% [0 0 0 0 0 0 0 0 0 0] alloc=128.50MB (134742016) draws=9000 vbo_draws=7000 vbo_ibo_draws=1000 vbo_idx=400000 vbo_bytes=1687040 frame_p50=4.00ms frame_p99=4.25ms submit_avg=0.20ms submit_p99=0.35ms present_gpu_avg=0.09ms present_gpu_worst=0.22ms
q3mtl: shutdown complete alloc_bytes=4194304 presenter_threads=0 frames=1000 draws=9000 pso_total=45 pso_after_frame1=0 geom_max=524288 vbo_allocs=1 vbo_bytes=1687040 vbo_draws=7000 vbo_ibo_draws=1000 vbo_idx=400000 sky_draws=100 fog_draws=0 dlight_draws=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=120 present_pass=0 present_bypass=0 present_inplace=1000
EOF
print -r -- "older session 1 from $HOME/prev" >"$cl_logs/q3-native.log.1"
print -r -- "flip header\n0 1.0 2.0" >"$cl_logs/flip-trace.log"
cat >"$cl_home/baseq3/qconsole.log" <<EOF
console line $HOME/cfg ip=198.51.100.7 key=$fake_q3key
^1Fragger99^7: console chat secret
say_team drop quad
^1Fragger99^7 connected
EOF
print -r -- "cpma console $fake_q3key" >"$cl_home/cpma/qconsole.log"

cat >"$cl_home/baseq3/q3config.cfg" <<EOF
bind w "+forward"
bind t "say private team callout"
seta name "^1Fragger99^7"
seta cl_cdkey "$fake_q3key"
seta password "CfgPassword1"
seta rconPassword "CfgRcon1"
seta r_mode "-2"
seta r_fullscreen "1"
seta r_gamma "1.3"
seta r_ext_multisample "4"
seta r_badpath "$fake_mac_path"
seta r_badip "203.0.113.99"
seta com_maxfps "250"
seta com_hunkMegs "128"
seta cl_renderer "metal"
seta cl_allowDownload "1"
seta in_mouse "1"
seta cg_fov "110"
EOF

printf '{"procPath":"%s","bug_type":"309"}\n' "$fake_mac_esc" >"$cl_diag/quake3e.aarch64-2026-12-10-001000.ips"
cat >"$cl_diag/FirstStart_2026-12-10_alices-studio.spin" <<'SPIN'
Path: /Applications/Quake III Native.app/Contents/MacOS/FirstStart
Host: alices-studio.local
SPIN
print -r -- '{"procPath":"/Applications/Quake III Native.app/Contents/MacOS/launch"}' >"$cl_diag/Quake III Native_2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Quake III Arena Native.app/Contents/MacOS/FirstStart"}' >"$cl_diag/Quake III Arena Native_2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Quake Live Native.app/Contents/MacOS/FirstStart"}' >"$cl_diag/FirstStart-other-app.ips"
print -r -- '{"procPath":"/Applications/Safari.app/Contents/MacOS/Safari"}' >"$cl_diag/Safari-2026-12-10.ips"
print -r -- 'bearer eyJ1234567890' >"$cl_diag/quake3e.aarch64-leaked.ips"

cl_unified="$cl_box/fake-log"
cat >"$cl_unified" <<'LOGSTUB'
#!/bin/sh
cat <<'OUT'
2026-12-10 00:05:01.100 E  quake3e.aarch64[1234:56] (IOGPU) IOGPUMetalError: command buffer fault
2026-12-10 00:05:02.200 E  SecretOtherApp[9999:10] (IOGPU) IOGPUMetalError: other app fault
2026-12-10 00:05:03.300 E  kernel[0:1] (AGXAccelerator) GPU fault in quake3e
OUT
LOGSTUB
chmod +x "$cl_unified"

cl_zip=$(PATH="$box/no-runtimes:$PATH" Q3N_WORK="$cl_work" Q3N_HOME="$cl_home" QOM_LOGS="$cl_logs" \
  Q3N_APP="$cl_app" Q3N_DIAG_DIR="$cl_diag" Q3N_COLLECT_SKIP_SYS=1 \
  Q3N_COLLECT_USER="$fake_user" Q3N_COLLECT_FULLNAME="Alice Quake" Q3N_COLLECT_HOSTNAME="alices-studio" \
  Q3N_SCREEN_LIMIT="120 8.3 16.7" Q3N_COLLECT_UNIFIED_LOG="$cl_unified" \
  "$here/q3-native.zsh" collect-logs "$cl_dest")
ok "collect-logs writes zip to dest_dir and prints path (zero perl/python)" eval '
  [[ -f "$cl_zip" && "${cl_zip:h}" == "$cl_dest" && "${cl_zip:t}" == Quake-III-Native-logs-*.zip ]]'
ok "collect-logs invoked zero perl or python" test ! -e "$box/runtime.calls"

cl_unz="$cl_box/unzipped"
mkdir -p "$cl_unz"
unzip -q "$cl_zip" -d "$cl_unz"
cl_root=("$cl_unz"/Quake-III-Native-logs-*(N/[1]))
cl_dir="$cl_root[1]"
ok "collect-logs zip contains expected logs, metadata, reports, left-out.txt, and NO q3key file" eval '
  [[ -f "$cl_dir/logs/q3-native.log" && -f "$cl_dir/logs/q3-native.log.1" &&
     -f "$cl_dir/logs/flip-trace.log" && -f "$cl_dir/logs/qconsole.log" && -f "$cl_dir/logs/qconsole-cpma.log" &&
     -f "$cl_dir/prefs.conf" && -f "$cl_dir/source.conf" && -f "$cl_dir/VERSION" &&
     -f "$cl_dir/session-report.txt" && -f "$cl_dir/game-graphics-settings.txt" &&
     -f "$cl_dir/system-info.txt" && -f "$cl_dir/gpu-errors.txt" && -f "$cl_dir/left-out.txt" ]] &&
  [[ -z "$(find "$cl_dir" -name q3key)" ]]'

ok "session-report.txt summarizes q3mtl init, stats, VRAM, shutdown, and present_inplace" eval '
  grep -qF "Init (1): device=\"Apple M5 Max\"" "$cl_dir/session-report.txt" &&
  grep -qF "Stats windows: 1 (frames=1000, shown=1000, dropped=1, late=2)" "$cl_dir/session-report.txt" &&
  grep -qF "pso_after_frame1=0" "$cl_dir/session-report.txt" &&
  grep -qF "present_pass=0 present_bypass=0 present_inplace=1000" "$cl_dir/session-report.txt"'

ok "game-graphics-settings.txt keeps allowlisted Q3 cvars and omits cl_cdkey, binds, passwords, paths, and IPs" eval '
  grep -qF "r_mode = -2" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_maxfps = 250" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_hunkMegs = 128" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "cl_renderer = metal" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "cg_fov = 110" "$cl_dir/game-graphics-settings.txt" &&
  ! grep -qiE "bind|callout|cl_cdkey|$fake_q3key|CfgPassword|CfgRcon|203\.0\.113|$fake_user|r_badpath|r_badip" "$cl_dir/game-graphics-settings.txt"'

ok "gpu-errors.txt counts other apps without naming them" eval '
  grep -qF "IOGPUMetalError: 1 in Quake III Native, 1 in other apps" "$cl_dir/gpu-errors.txt" &&
  ! grep -qF "SecretOtherApp" "$cl_dir/gpu-errors.txt"'

ok "crash-reports collects only Q3 Native reports, redacts hostname in filename, and excludes foreign/leaked reports" eval '
  [[ -f "$cl_dir/crash-reports/quake3e.aarch64-2026-12-10-001000.ips" &&
     -f "$cl_dir/crash-reports/FirstStart_2026-12-10_HOST.spin" &&
     -f "$cl_dir/crash-reports/Quake III Native_2026-12-10.ips" &&
     -f "$cl_dir/crash-reports/Quake III Arena Native_2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/FirstStart-other-app.ips" &&
     ! -e "$cl_dir/crash-reports/Safari-2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/quake3e.aarch64-leaked.ips" ]] &&
  grep -qF "crash-reports/quake3e.aarch64-leaked.ips" "$cl_dir/left-out.txt"'

ok "redaction replaced usernames, paths, Steam IDs, CD keys, tokens, and credentials while preserving loopback and versions" eval '
  grep -qF "~/Quake3Native.app" "$cl_dir/logs/q3-native.log" &&
  grep -qF "steam=STEAMID" "$cl_dir/logs/q3-native.log" &&
  grep -qF "cdkey_raw=REDACTED cdkey_dash=REDACTED" "$cl_dir/logs/q3-native.log" &&
  grep -qF "cl_cdkey=\"REDACTED\"" "$cl_dir/logs/q3-native.log" &&
  grep -qF "cl_guid=REDACTED" "$cl_dir/logs/q3-native.log" &&
  grep -qF '\''userinfo: \name\Bob\cl_guid\REDACTED\password\REDACTED\rate\25000'\'' "$cl_dir/logs/q3-native.log" &&
  grep -qF "loopback=127.0.0.1 version=v1.32.3.4" "$cl_dir/logs/q3-native.log" &&
  grep -qF "password=REDACTED" "$cl_dir/logs/q3-native.log" &&
  grep -qF "rconPassword \"REDACTED\"" "$cl_dir/logs/q3-native.log" &&
  grep -qF "token: \"REDACTED\"" "$cl_dir/logs/q3-native.log"'

ok "zero private values, CD keys, chat lines, or credentials leak anywhere in collected zip" eval '
  ! grep -riF -e "$HOME" -e "$fake_user" -e "Alice Quake" -e "alices-studio" -e "$fake_steam64" \
    -e "$fake_q3key" -e "$fake_q3key_dash" -e "OTHERKEY12345678" -e "INLINEKEY9999" -e "DEAD1234BEEF5678" \
    -e "0123456789ABCDEF" -e "hunter2" \
    -e "Fragger99" -e "fragger#1234" -e "team chat secret" -e "private lobby chat" -e "console chat secret" -e "drop quad" \
    -e "203.0.113.42" -e "198.51.100.7" -e "2001:db8::42" -e "2001:db8::99" -e "alice@example.org" \
    -e "SuperSecret1" -e "RconSecret2" -e "TokSecret3" -e "C02XYZ123456" -e "eyJ1234567890" "$cl_dir"'

print -r -- "not-a-dir" >"$cl_box/blocked-dest"
cl_fb_zip=$(Q3N_WORK="$cl_work" Q3N_HOME="$cl_home" QOM_LOGS="$cl_logs" \
  Q3N_APP="$cl_app" Q3N_DIAG_DIR="$cl_box/no-diag" Q3N_COLLECT_SKIP_SYS=1 \
  "$here/q3-native.zsh" collect-logs "$cl_box/blocked-dest")
ok "collect-logs falls back to QOM_LOGS when destination is not writable" eval '[[ -f "$cl_fb_zip" && "${cl_fb_zip:h}" == "$cl_logs" ]]'

cl_big_logs="$cl_box/big-logs"
mkdir -p "$cl_big_logs"
{
  print -r -- "=== BIG_HEADER_SENTINEL"
  yes "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" | head -n 90000 || true
  print -r -- "=== BIG_TAIL_SENTINEL"
} >"$cl_big_logs/q3-native.log"
cl_big_zip=$(Q3N_WORK="$cl_work" Q3N_HOME="$cl_home" QOM_LOGS="$cl_big_logs" \
  Q3N_APP="$cl_app" Q3N_DIAG_DIR="$cl_box/no-diag" Q3N_COLLECT_SKIP_SYS=1 \
  "$here/q3-native.zsh" collect-logs "$cl_box/big-out")
cl_big_unz="$cl_box/big-unz"
mkdir -p "$cl_big_unz"
unzip -q "$cl_big_zip" -d "$cl_big_unz"
cl_big_dir=("$cl_big_unz"/Quake-III-Native-logs-*(N/[1]))
ok "collect-logs trims >5MB q3-native.log while preserving header and tail" eval '
  grep -qF "BIG_HEADER_SENTINEL" "$cl_big_dir[1]/logs/q3-native.log" &&
  grep -qF "trimmed to header + last 5 MB" "$cl_big_dir[1]/logs/q3-native.log" &&
  grep -qF "BIG_TAIL_SENTINEL" "$cl_big_dir[1]/logs/q3-native.log" &&
  (( $(wc -c <"$cl_big_dir[1]/logs/q3-native.log") < 5100000 ))'

lic_app="$box/lic-test/Quake3Native.app"
lic_q3e="$box/lic-q3e"
lic_sdl="$box/lic-sdl"
mkdir -p "$lic_app/Contents/Resources/Fonts" "$lic_app/Contents/Frameworks/Sparkle.framework" "$lic_q3e" "$lic_sdl"
print -r -- "GPL2" >"$lic_q3e/COPYING.txt"
print -r -- "ZLIB" >"$lic_sdl/LICENSE.txt"
print -r -- "SPARKLE" >"$box/sparkle-lic.txt"
ok "put_licenses stages all release LICENSES including applauncher-LGPL-2.1.txt and launcher-kit-MIT.txt" eval '
  ROOT="$repo" SHARED="$shared" Q3N_APP="$lic_app" Q3N_Q3E_SRC="$lic_q3e" Q3N_SDL3_SRC="$lic_sdl" \
  Q3N_CLIENT_EXE="$EXE" Q3_URL="https://example.invalid/q3e" Q3_COMMIT="deadbeef" \
  Q3_SDL3_URL="https://example.invalid/sdl" Q3_SDL3_COMMIT="cafebabe" SPARKLE_LICENSE="$box/sparkle-lic.txt" \
  zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^put_licenses()/,/^}/p" "'"$here"'/q3-native.zsh")"
    put_licenses
    source "'"$repo"'/scripts/release/quake3-native.zsh"
    for f in "${LICENSES[@]}"; do
      [[ -s "$Q3N_APP/Contents/Resources/Licenses/$f" ]] || { print -u2 -r -- "missing staged license: $f"; exit 1; }
    done
  '\'' &&
  cmp -s "$shared/applauncher/LICENSE" "$lic_app/Contents/Resources/Licenses/applauncher-LGPL-2.1.txt" &&
  cmp -s "$shared/kit/LICENSE" "$lic_app/Contents/Resources/Licenses/launcher-kit-MIT.txt" &&
  grep -qF "Contents/MacOS/launch" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "applauncher-LGPL-2.1.txt" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "Contents/MacOS/FirstStart" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "launcher-kit-MIT.txt" "$lic_app/Contents/Resources/Licenses/README.txt"'

lk_dir="$cl_box/leak-unit"
mkdir -p "$lk_dir"
: >"$lk_dir/empty"
print -r -- "Fragger99" >"$lk_dir/plong"
print -r -- "$fake_q3key" >"$lk_dir/keys"
ok "collect_leak_check fails closed on unredacted q3key, cl_cdkey, Q3 infostrings, IPv6, Steam3, passwords, MAC, player name, and chat" \
  zsh -c '
    set -euo pipefail
    d=$1 here=$2 fake_q3key=$3
    eval "$(sed -n "/^collect_leak_check()/,/^}/p" "$here/q3-native.zsh")"
    for s in \
      "IPv6:2001:db8::42" \
      "[U:1:987654]" \
      "seta password SecretPass" \
      "seta cl_cdkey ABCD1234" \
      "raw $fake_q3key here" \
      "aa:bb:cc:dd:ee:ff" \
      "Fragger99 entered" \
      '\''userinfo: \name\Bob\cl_guid\0123CDEF\password\hunter2\rate\25000'\''; do
      print -r -- "$s" >"$d/case.txt"
      if collect_leak_check "$d/case.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" "$d/keys" 0; then exit 1; fi
    done
    print -r -- "^1Other^7: leaked chat" >"$d/chat.txt"
    if collect_leak_check "$d/chat.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/empty" "$d/empty" "$d/keys" 1; then exit 1; fi
    print -r -- '\''IPv6:IP [U:1:STEAMID] seta password REDACTED seta cl_cdkey REDACTED MAC-ADDRESS PLAYER entered \cl_guid\REDACTED\password\REDACTED\rate\25000'\'' >"$d/clean.txt"
    collect_leak_check "$d/clean.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" "$d/keys" 1
  ' _ "$lk_dir" "$here" "$fake_q3key"

ok "collect_redact preserves home-path boundary so longer sibling usernames are not mangled into ~suffix" eval '
  zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^collect_redact()/,/^}/p" "'"$here"'/q3-native.zsh")"
    d="'"$lk_dir"'"
    u_pfx="/Users/"
    out=$(HOME="${u_pfx}alex" collect_redact "$d/empty" "$d/empty" "$d/empty" "" "$d/empty" "$d/empty" "$d/empty" 0 <<<"${u_pfx}alex/q3 ${u_pfx}alexander/secret")
    [[ "$out" == "~/q3 ${u_pfx}USER/secret" ]]
  '\'''

mi_box="$box/mod-installer"
mi_work="$mi_box/work"
mi_home="$mi_box/home"
mi_zips="$mi_box/zips"
mkdir -p "$mi_work" "$mi_home/baseq3" "$mi_zips"
sized_zip "$mi_home/baseq3/pak0.pk3" 256
mi_q() { Q3N_WORK="$mi_work" Q3N_HOME="$mi_home" "$here/q3-native.zsh" "$@" 2>&1; }

mi_cat_init=$(PATH="$box/no-runtimes:$PATH" mi_q mod-catalog)
is "mod-catalog outputs key=value lines only (zero perl/python)" "$(print -r -- "$mi_cat_init" | grep -c -v '^[a-z0-9_]*=')" 0
is "mod-catalog initially lists all 4 mods available" "$(print -r -- "$mi_cat_init" | sed -n 's/^mod_catalog_installed=//p')|$(print -r -- "$mi_cat_init" | sed -n 's/^mod_catalog_available=//p')" "|cpma,cpma-mappack,osp,defrag"
ok "install-mod rejects unknown mod ID, path traversal ID, URL override, and missing override" eval '
  ! mi_q install-mod bogus &&
  ! mi_q install-mod ../cpma &&
  ! Q3N_MOD_ARCHIVE_OVERRIDE="https://example.invalid/mod.zip" mi_q install-mod cpma &&
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/nonexistent.zip" mi_q install-mod cpma'

python3 -B - "$mi_zips" <<'PY'
import io, os, stat, sys, zipfile

out = sys.argv[1]

def make_pk3_bytes(marker):
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as zf:
        zf.writestr("scripts/marker.txt", marker.encode("ascii"))
    return buf.getvalue()

def write_zip(name, entries):
    with zipfile.ZipFile(os.path.join(out, name), "w", zipfile.ZIP_DEFLATED) as zf:
        for item, data in entries:
            if isinstance(item, zipfile.ZipInfo):
                zf.writestr(item, data)
            else:
                zf.writestr(item, data)

write_zip("cpma.zip", [
    ("cpma/", b""),
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("cpma-153")),
    ("cpma/hud/", b""),
    ("cpma/hud/default.cfg", b"!DEFAULT { font cpma }\n"),
    ("cpma/docs/readme.txt", b"CPMA 1.53\n"),
])

write_zip("cpma-reinstall.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("cpma-153-v2")),
    ("cpma/q3config.cfg", b'seta name "OVERWRITTEN"\n'),
    ("cpma/autoexec.cfg", b"echo OVERWRITTEN\n"),
    ("cpma/hud/default.cfg", b"OVERWRITTEN_DEFAULT_HUD\n"),
    ("cpma/hud/q3mac4k.cfg", b"OVERWRITTEN_4K_HUD\n"),
])

write_zip("cpma-mappack.zip", [
    ("map_cpm1a.pk3", make_pk3_bytes("cpm1a")),
    ("map_cpm22.pk3", make_pk3_bytes("cpm22")),
])

write_zip("osp.zip", [
    ("osp/", b""),
    ("osp/z-osp-extra.pk3", make_pk3_bytes("osp-103a")),
    ("osp/1v1.cfg", b"echo stock-osp-1v1\n"),
    ("osp/docs/osp.txt", b"OSP 1.03a\n"),
])

write_zip("defrag.zip", [
    ("defrag/", b""),
    ("defrag/zz-defrag.pk3", make_pk3_bytes("defrag-19127")),
    ("defrag/docs/defrag.txt", b"DeFRaG 1.91.27\n"),
])

write_zip("evil-zipslip.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("ok")),
    ("cpma/../../evil.txt", b"pwned"),
])

write_zip("evil-abs.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("ok")),
    ("/tmp/q3n-evil.txt", b"pwned"),
])

write_zip("evil-backslash.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("ok")),
    ("cpma\\..\\evil.txt", b"pwned"),
])

write_zip("evil-drive.zip", [
    ("C:/evil.pk3", make_pk3_bytes("pwned")),
])

sym = zipfile.ZipInfo("cpma/evil_link")
sym.create_system = 3
sym.external_attr = (stat.S_IFLNK | 0o777) << 16
write_zip("evil-symlink.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("ok")),
    (sym, b"/etc/passwd"),
])

write_zip("evil-baseq3.zip", [
    ("cpma/z-cpma-pak153.pk3", make_pk3_bytes("ok")),
    ("baseq3/z_unpure.pk3", make_pk3_bytes("evil")),
])

write_zip("evil-mappack-baseq3.zip", [
    ("map_cpm1a.pk3", make_pk3_bytes("ok")),
    ("baseq3/z_unpure.pk3", make_pk3_bytes("evil")),
])

write_zip("evil-wrong-dir.zip", [
    ("osp/z-osp-extra.pk3", make_pk3_bytes("wrong")),
])

with open(os.path.join(out, "corrupt.zip"), "wb") as f:
    f.write(b"not a zip archive at all")
PY

print -r -- 'seta name "BaseQ3Player"' >"$mi_home/baseq3/q3config.cfg"
ok "install-mod cpma installs atomically with zero perl/python, writes 4K SuperHUD, and never creates cpma/q3config.cfg" eval '
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/cpma.zip" mi_q install-mod cpma &&
  [[ -f "$mi_home/cpma/z-cpma-pak153.pk3" && -f "$mi_home/cpma/hud/default.cfg" && -f "$mi_home/cpma/hud/q3mac4k.cfg" ]] &&
  [[ ! -e "$mi_home/cpma/q3config.cfg" ]] &&
  grep -qxF '\''seta name "BaseQ3Player"'\'' "$mi_home/baseq3/q3config.cfg" &&
  grep -qF "!DEFAULT" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "StatusBar_HealthCount" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "StatusBar_ArmorCount" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "StatusBar_AmmoCount" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "GameTime" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "WeaponList" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "Score_OWN" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "Score_NME" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qF "Chat1" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  [[ ! -x "$mi_home/cpma/z-cpma-pak153.pk3" ]] &&
  [[ -z "$(print -l "$mi_home"/.q3n-mod.*(N))" ]]'

mi_launch_logs="$mi_box/launch-logs"
make_baseq3_paks "$mi_work/data/imported/baseq3" 8
ln -s "$mi_work/data/imported" "$mi_work/data/current"
ok "first CPMA launch passes +set ch_file q3mac4k when cpma/q3config.cfg does not exist (preserving baseq3/q3config.cfg inheritance)" eval '
  QOM_LOGS="$mi_launch_logs" Q3N_DATA="$mi_work/data/imported" Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" mi_q launch --mod cpma &&
  grep -qxF "cvar:fs_game=cpma" "$mi_launch_logs/q3-native.log" &&
  grep -qxF "cvar:ch_file=q3mac4k" "$mi_launch_logs/q3-native.log"'

is "after install-mod cpma: catalog marks cpma installed and cpma-mappack still available" \
  "$(PATH="$box/no-runtimes:$PATH" mi_q mod-catalog | sed -n 's/^mod_catalog_installed=//p')|$(PATH="$box/no-runtimes:$PATH" mi_q mod-catalog | sed -n 's/^mod_catalog_available=//p')" \
  "cpma|cpma-mappack,osp,defrag"

print -r -- 'seta name "CustomCPMAPlayer"' >"$mi_home/cpma/q3config.cfg"
print -r -- 'echo user-autoexec' >"$mi_home/cpma/autoexec.cfg"
print -r -- '# custom user 4k hud' >"$mi_home/cpma/hud/q3mac4k.cfg"
print -r -- '# custom user default hud' >"$mi_home/cpma/hud/default.cfg"
print -r -- '# extra custom hud' >"$mi_home/cpma/hud/myhud.cfg"
ok "CPMA launch omits +set ch_file q3mac4k once cpma/q3config.cfg exists" eval '
  QOM_LOGS="$mi_launch_logs" Q3N_DATA="$mi_work/data/imported" Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" mi_q launch --mod cpma &&
  grep -qxF "cvar:fs_game=cpma" "$mi_launch_logs/q3-native.log" &&
  ! grep -q "^cvar:ch_file=" "$mi_launch_logs/q3-native.log"'
ok "reinstalling cpma preserves existing q3config.cfg, autoexec.cfg, and custom hud/*.cfg files" eval '
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/cpma-reinstall.zip" mi_q install-mod cpma &&
  grep -qxF '\''seta name "CustomCPMAPlayer"'\'' "$mi_home/cpma/q3config.cfg" &&
  grep -qxF "echo user-autoexec" "$mi_home/cpma/autoexec.cfg" &&
  grep -qxF "# custom user 4k hud" "$mi_home/cpma/hud/q3mac4k.cfg" &&
  grep -qxF "# custom user default hud" "$mi_home/cpma/hud/default.cfg" &&
  grep -qxF "# extra custom hud" "$mi_home/cpma/hud/myhud.cfg"'

ok "install-mod cpma-mappack extracts root map_*.pk3 into cpma/ and NEVER baseq3/" eval '
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/cpma-mappack.zip" mi_q install-mod cpma-mappack &&
  [[ -f "$mi_home/cpma/map_cpm1a.pk3" && -f "$mi_home/cpma/map_cpm22.pk3" ]] &&
  [[ "$(ls -1 "$mi_home/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3,q3config.cfg," ]]'

ok "install-mod osp extracts cleanly into osp/ and reinstall preserves edited mod .cfg files" eval '
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/osp.zip" mi_q install-mod osp &&
  [[ -f "$mi_home/osp/z-osp-extra.pk3" && -f "$mi_home/osp/docs/osp.txt" ]] &&
  grep -qxF "echo stock-osp-1v1" "$mi_home/osp/1v1.cfg" &&
  print -r -- "echo custom-osp-1v1" >"$mi_home/osp/1v1.cfg" &&
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/osp.zip" mi_q install-mod osp &&
  grep -qxF "echo custom-osp-1v1" "$mi_home/osp/1v1.cfg"'

ok "install-mod defrag extracts cleanly into defrag/" eval '
  PATH="$box/no-runtimes:$PATH" Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/defrag.zip" mi_q install-mod defrag &&
  [[ -f "$mi_home/defrag/zz-defrag.pk3" && -f "$mi_home/defrag/docs/defrag.txt" ]]'

is "after installing all 4 mods: mod-catalog marks all 4 installed" \
  "$(PATH="$box/no-runtimes:$PATH" mi_q mod-catalog | sed -n 's/^mod_catalog_installed=//p')|$(PATH="$box/no-runtimes:$PATH" mi_q mod-catalog | sed -n 's/^mod_catalog_available=//p')" \
  "cpma,cpma-mappack,osp,defrag|"
is "mods discovers cpma, defrag, and osp after install-mod" \
  "$(PATH="$box/no-runtimes:$PATH" mi_q mods | sed -n 's/^mods_ids=//p')" \
  "baseq3,cpma,defrag,osp"

mi_sec_home="$mi_box/sec-home"
mkdir -p "$mi_sec_home/baseq3"
sized_zip "$mi_sec_home/baseq3/pak0.pk3" 256
sec_q() { Q3N_WORK="$mi_work" Q3N_HOME="$mi_sec_home" "$here/q3-native.zsh" "$@" 2>&1; }

ok "install-mod rejects zip-slip (../) entry without extracting" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-zipslip.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-zipslip.zip" sec_q install-mod cpma &&
  has "$out" "path traversal rejected" &&
  [[ ! -e "$mi_sec_home/cpma" && ! -e "$mi_box/evil.txt" ]]'

ok "install-mod rejects absolute path (/tmp/...) entry" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-abs.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-abs.zip" sec_q install-mod cpma &&
  has "$out" "absolute path rejected" &&
  [[ ! -e "/tmp/q3n-evil.txt" && ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects backslash path traversal entry" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-backslash.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-backslash.zip" sec_q install-mod cpma &&
  has "$out" "backslash path rejected" &&
  [[ ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects Windows drive-prefixed path entry" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-drive.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-drive.zip" sec_q install-mod cpma &&
  has "$out" "drive-prefixed path rejected" &&
  [[ ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects symlink (S_IFLNK) entry completely" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-symlink.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-symlink.zip" sec_q install-mod cpma &&
  has "$out" "symlink entry rejected" &&
  [[ ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects baseq3/ write in prefix archive (sv_pure 1 guard)" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-baseq3.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-baseq3.zip" sec_q install-mod cpma &&
  has "$out" "baseq3/" &&
  [[ "$(ls -1 "$mi_sec_home/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3," && ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects baseq3/ write in flat cpma-mappack archive (sv_pure 1 guard)" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-mappack-baseq3.zip" sec_q install-mod cpma-mappack || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-mappack-baseq3.zip" sec_q install-mod cpma-mappack &&
  has "$out" "baseq3/" &&
  [[ "$(ls -1 "$mi_sec_home/baseq3" | LC_ALL=C sort | tr "\n" ",")" == "pak0.pk3," && ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects entry escaping expected mod directory" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-wrong-dir.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/evil-wrong-dir.zip" sec_q install-mod cpma &&
  has "$out" "escapes expected mod directory" &&
  [[ ! -e "$mi_sec_home/osp" && ! -e "$mi_sec_home/cpma" ]]'

ok "install-mod rejects corrupt/non-ZIP archive cleanly" eval '
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/corrupt.zip" sec_q install-mod cpma &&
  [[ ! -e "$mi_sec_home/cpma" ]]'

mkdir -p "$mi_box/symlink-escape-target"
ln -s "$mi_box/symlink-escape-target" "$mi_sec_home/osp"
ok "install-mod refuses symlinked target mod directory" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/osp.zip" sec_q install-mod osp || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/osp.zip" sec_q install-mod osp &&
  has "$out" "symlinked mod directory" &&
  [[ ! -e "$mi_box/symlink-escape-target/z-osp-extra.pk3" ]]'
rm -f "$mi_sec_home/osp"

ok "install-mod refuses while quake3e is running" eval '
  out=$(Q3N_HOME="$mi_sec_home" Q3N_STORE="$mi_work/data" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    q3_running() { return 0; }
    busy_now() { return 0; }
    eval \"\$(sed -n \"/^mod_catalog_meta()/,/^}/p\" \"$here/q3-native.zsh\")\"
    eval \"\$(sed -n \"/^cmd_install_mod()/,/^}/p\" \"$here/q3-native.zsh\")\"
    cmd_install_mod cpma
  " 2>&1 || true)
  has "$out" "Quake III Arena is running"'

mkdir -p "$mi_work/data"
print -r -- "install-mod-osp $$" >"$mi_work/data/busy"
ok "install-mod refuses while another busy operation is running" eval '
  out=$(Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/cpma.zip" sec_q install-mod cpma || true)
  ! Q3N_MOD_ARCHIVE_OVERRIDE="$mi_zips/cpma.zip" sec_q install-mod cpma &&
  has "$out" "install-mod-osp is still running"'
ok "launch refuses while a mod install is in progress" eval '
  out=$(QOM_LOGS="$mi_launch_logs" Q3N_DATA="$mi_work/data/imported" Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" mi_q launch --mod cpma || true)
  ! QOM_LOGS="$mi_launch_logs" Q3N_DATA="$mi_work/data/imported" Q3N_LAUNCH_FOREGROUND=1 Q3N_LAUNCH_BIN="$box/q3e.stand-in" mi_q launch --mod cpma &&
  has "$out" "install-mod-osp is still running"'
rm -f "$mi_work/data/busy"
ok "no leftover .q3n-mod staging directories remain after success or rejection" eval '
  [[ -z "$(print -l "$mi_home"/.q3n-mod.*(N) "$mi_sec_home"/.q3n-mod.*(N))" ]]'
ok "zero perl/python calls during mod-catalog and install-mod runs" test ! -e "$box/runtime.calls"

rel_app="$box/release-check/Quake III Native.app"
ok "standalone release app bundle passes release_check with zero host paths and rejects forbidden binaries/art/debug/host-paths" zsh -c '
  set -euo pipefail
  repo=$1 here=$2 fs=$3 app=$4 box=$5
  cd "$repo"
  source scripts/release/quake3-native.zsh
  env -u Q3N_BUNDLE_ID -u Q3N_BUNDLE_NAME Q3N_BUNDLE=app Q3N_FIRSTSTART="$fs" \
    Q3N_APP="$app" Q3N_APP_VERSION="$APP_VERSION" \
    Q3N_FEED_URL=https://quake3.onmac.io/appcast.xml \
    Q3N_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== \
    "$here/q3-native.zsh" bundle-conf
  sed -E "s|^run quake3e\..*|run quake3e.aarch64|" "$app/Contents/Resources/launcher.conf" >"$app/Contents/Resources/launcher.conf.tmp"
  mv "$app/Contents/Resources/launcher.conf.tmp" "$app/Contents/Resources/launcher.conf"
  print -r -- game >"$app/Contents/MacOS/quake3e.aarch64"
  print -r -- MTLB >"$app/Contents/Resources/q3mtl.metallib"
  print -r -- car >"$app/Contents/Resources/Assets.car"
  print -r -- icns >"$app/Contents/Resources/AppIcon.icns"
  print -r -- "commit deadbeef" >"$app/Contents/Resources/VERSION"
  grep -q "<key>CFBundleName</key><string>Quake III Native</string>" "$app/Contents/Info.plist"
  grep -q "<key>CFBundleIdentifier</key><string>cz.jandrly.quake3onmac</string>" "$app/Contents/Info.plist"
  grep -qF "<key>CFBundleShortVersionString</key><string>$APP_VERSION</string>" "$app/Contents/Info.plist"
  grep -qF "<key>CFBundleVersion</key><string>$APP_VERSION</string>" "$app/Contents/Info.plist"
  grep -q "<key>SUFeedURL</key><string>https://quake3.onmac.io/appcast.xml</string>" "$app/Contents/Info.plist"
  ! grep -q -F -e "$box" -e "$repo" -e "$HOME" "$app/Contents/Info.plist" "$app/Contents/Resources/launcher.conf" "$app/Contents/Resources/first-start.conf"
  [[ "$(release_commit "$app")" == "deadbeef" ]]
  [[ "$(release_macho "$app" | tr "\n" ",")" == "Contents/MacOS/quake3e.aarch64,Contents/MacOS/FirstStart," ]]
  [[ "${ENTITLEMENTS_MACHO[*]}" == "Contents/MacOS/quake3e.aarch64" && "$ENTITLEMENTS_APP" == "0" ]]
  wrong=$(release_check "$app")
  [[ -z "$wrong" ]] || { print -u2 -r -- "unexpected release_check errors: $wrong"; exit 1; }
  for bad_bin in libglmt.dylib libvulkan.dylib libSDL3.dylib; do
    print -r -- bad >"$app/Contents/MacOS/$bad_bin"
    [[ "$(release_check "$app")" == *"forbidden glmt/opengl/vulkan/dynamic-SDL binaries"* ]]
    rm -f "$app/Contents/MacOS/$bad_bin"
  done
  print -r -- extra >"$app/Contents/Resources/Art/extra.png"
  [[ "$(release_check "$app")" == *"unexpected Contents/Resources/Art contents"* ]]
  rm -f "$app/Contents/Resources/Art/extra.png"
  conf="$app/Contents/Resources/launcher.conf"
  cp "$conf" "$conf.orig"
  print -r -- "env Q3M_DEBUG=1" >>"$conf"
  [[ "$(release_check "$app")" == *"sets Q3M_DEBUG"* ]]
  cp "$conf.orig" "$conf"
  print -r -- "env Q3M_STATS=10" >>"$conf"
  [[ "$(release_check "$app")" == *"sets Q3M_STATS"* ]]
  cp "$conf.orig" "$conf"
  print -r -- "env BAD_HOST=""/Users/""builder/work" >>"$conf"
  [[ "$(release_check "$app")" == *"names a folder of the build machine"* ]]
  cp "$conf.orig" "$conf"
  print -r -- "env BAD_HOST=""/home/""builder/work" >>"$conf"
  [[ "$(release_check "$app")" == *"names a folder of the build machine"* ]]
  mv "$conf.orig" "$conf"
' _ "$repo" "$here" "$fs" "$rel_app" "$box"

print -r -- "$checks checks, $failures failures"
[[ -n "${1:-}" ]] || rm -rf "$box"
(( failures == 0 ))
