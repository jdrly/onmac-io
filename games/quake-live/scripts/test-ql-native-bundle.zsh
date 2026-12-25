#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h}"
shared="${repo:h}/shared"
export QLN_FIRSTSTART=0
unset QLN_BUNDLE QLN_APP QLN_DATA QLN_HOME QLN_STORE QLN_WORK QLN_FEED_URL QLN_ED_PUBLIC_KEY QLN_APP_VERSION QLN_EXTRA_BOTTLES QLN_STEAM_DEPOT QLN_STEAM_QL_DIR QLN_IMPORT_CONFIG QLN_FPS QLN_SPARKLE QLN_BUILD_LOCK QLN_SIGN_IDENTITY QLN_ENTITLEMENTS QL_LOGS QL_DOWNLOADS QL_FPS MACOSX_DEPLOYMENT_TARGET QOM_LOGS QOM_ROOT QOM_SHARED

portable=1
if [[ "${1:-}" == --darwin ]]; then
  [[ "$(uname -s)" == Darwin ]] || { print -u2 -r -- "--darwin runs the macOS part of this test on a Mac"; exit 1; }
  portable=0
  shift
fi

box="${1:-${TMPDIR:-/tmp}/ql-native bundle test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/user home"
mkdir -p "$HOME"
export QL_WORK="$box/work dir"
export QLN_BUNDLE_ID=cz.jandrly.quakeonmac.quakelive.test
export QLN_BUNDLE_NAME="Quake Live Native test"

case "$(uname -m)" in
  arm64|aarch64) arch=arm64 ;;
  x86_64|amd64)  arch=x86_64 ;;
  *)             arch="$(uname -m)" ;;
esac
EXE="ioquakelive.$arch"
PAK00_SIZE=962052238

qln="$QL_WORK/ql-native"
store="$qln/data"
q() { "$here/ql-native.zsh" "$@" 2>&1; }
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
  local f=$1 sz=$2
  sized "$f" "$sz"
  printf 'PK\003\004' | dd of="$f" bs=1 count=4 conv=notrunc 2>/dev/null
  printf 'PK\005\006' | dd of="$f" bs=1 count=4 seek=$((sz - 22)) conv=notrunc 2>/dev/null
}
pl() { sed -n "s|.*<key>$1</key><string>\([^<]*\)</string>.*|\1|p" "$2"; }

cat >"$box/ioql.stand-in" <<'GAME'
#!/bin/sh
echo "HOME=$HOME"
echo "QLM_PRESENT=$QLM_PRESENT"
echo "QLM_ONE_ON_ITS_WAY=$QLM_ONE_ON_ITS_WAY"
echo "QLM_STATS=$QLM_STATS"
echo "MTL_HUD_ENABLED=$MTL_HUD_ENABLED"
echo "SDL_SPACES=$SDL_VIDEO_MAC_FULLSCREEN_SPACES"
echo "QLN_WORK=$QLN_WORK"
echo "QLN_STORE=$QLN_STORE"
echo "QLN_HOME=$QLN_HOME"
echo "QOM_LOGS=$QOM_LOGS"
echo "FOLDER=$APPLAUNCHER_FOLDER"
prev=
for a in "$@"; do
  echo "arg=$a"
  case "$prev" in fs_basepath|fs_homepath|cl_renderer|com_maxfps|r_swapInterval|r_fullscreen|r_mode)
    echo "cvar:$prev=$a"
    ;;
  esac
  prev=$a
done
GAME
chmod +x "$box/ioql.stand-in"
install_standin() { cp "$box/ioql.stand-in" "$1/Contents/MacOS/$EXE"; chmod +x "$1/Contents/MacOS/$EXE"; }

mkdir -p "$box/no-wine"
for t in wine wineserver; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 98\n' "$box/wine.calls" >"$box/no-wine/$t"
  chmod +x "$box/no-wine/$t"
done
export PATH="$box/no-wine:$PATH"

ok "checkout bundle-conf compiles applauncher" q bundle-conf
app="$qln/QuakeLive.app"
conf="$app/Contents/Resources/launcher.conf"
plist="$app/Contents/Info.plist"
ok "checkout bundle has launch, Info.plist, PkgInfo, launcher.conf" eval '[[ -x "$app/Contents/MacOS/launch" && -f "$plist" && -f "$app/Contents/PkgInfo" && -f "$conf" ]]'
is "checkout Info.plist CFBundleExecutable" "$(pl CFBundleExecutable "$plist")" "launch"
dev_ver=1.0.0
[[ ! -f "$repo/scripts/release/quakelive-native.zsh" ]] || dev_ver=$(sed -n 's/^APP_VERSION=//p' "$repo/scripts/release/quakelive-native.zsh" | head -1)
is "checkout Info.plist CFBundleShortVersionString" "$(pl CFBundleShortVersionString "$plist")" "${dev_ver}-dev"
is "checkout Info.plist CFBundleIconFile" "$(pl CFBundleIconFile "$plist")" "AppIcon"
is "checkout Info.plist CFBundleIconName" "$(pl CFBundleIconName "$plist")" "AppIcon"
is "checkout Info.plist LSApplicationCategoryType" "$(pl LSApplicationCategoryType "$plist")" "public.app-category.action-games"
is "checkout Info.plist LSMinimumSystemVersion (no FirstStart)" "$(pl LSMinimumSystemVersion "$plist")" "15.0"
ok "checkout Info.plist has LSSupportsGameMode, NSHighResolutionCapable, and NSDesktopFolderUsageDescription" eval 'grep -q "<key>LSSupportsGameMode</key><true/>" "$plist" && grep -q "<key>NSHighResolutionCapable</key><true/>" "$plist" && [[ "$(pl NSDesktopFolderUsageDescription "$plist")" == "Collect Logs saves its zip file to your Desktop." ]]'
ok "checkout bundle without FirstStart has no window or gate lines" eval '! grep -q -E "^(window|gate|window-if|daily) " "$conf" && [[ ! -e "$app/Contents/MacOS/FirstStart" ]]'
ok "checkout launcher.conf has zero QLM_STATS, zero hardcoded com_maxfps, and uses args-env QLN_LAUNCH_ARGS" eval '
  ! grep -q "QLM_STATS" "$conf" &&
  ! grep -q "com_maxfps" "$conf" &&
  grep -q -x "args-env QLN_LAUNCH_ARGS" "$conf"'
ok "checkout launcher.conf has zero GLMT_ or opengl1 references" eval '! grep -q -E "GLMT_|opengl1|libglmt" "$conf"'
install_standin "$app"

start_app() {
  local bundle=$1; shift
  env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$@" "$bundle/Contents/MacOS/launch" 2>&1
}

out=$(start_app "$app"); code=$?
ok "missing pak00.pk3 everywhere: refuses with alert and does not start game" eval '(( code == 1 )) && has "$out" "None of the game'\''s folders has baseq3/pak00.pk3." && [[ ! -s "$QL_WORK/logs/ql-native.log" ]]'

out=$(start_app "$app" "QOM_LOGS="); code=$?
ok "empty QOM_LOGS handed over: refuses naming QOM_LOGS" eval '(( code == 1 )) && has "$out" "(QOM_LOGS)" && [[ ! -e /ql-native.log ]]'

appbundle_depot="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_282440/depot_282441"
depot_dir="$HOME/Library/Application Support/Steam/steamapps/content/app_282440/depot_282441"
is "no depot/bottles anywhere: depot=absent" "$(value depot)" "absent"
is "no depot/bottles anywhere: default depot_dir matches platform" "$(value depot_dir)" "$([[ "$(uname -s)" == Darwin ]] && print -r -- "$appbundle_depot" || print -r -- "$depot_dir")"
is "no depot/bottles anywhere: steam=absent" "$(value steam)" "absent"
is "no depot/bottles anywhere: ready=0" "$(value ready)" "0"

sized "$depot_dir/baseq3/pak00.pk3" 1048576
is "partial depot reports depot=downloading" "$(value depot)" "downloading"
is "partial depot reports depot_pak_bytes" "$(value depot_pak_bytes)" "1048576"
ok "partial depot refuses use depot" eval '! q use depot'

sized "$depot_dir/baseq3/pak00.pk3" $PAK00_SIZE
printf 'PK\003\004' | dd of="$depot_dir/baseq3/pak00.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "pre-sized depot pak00.pk3 missing ZIP EOCD reports depot=downloading" "$(value depot)" "downloading"
ok "pre-sized depot pak00.pk3 missing ZIP EOCD refuses use depot" eval '! q use depot'

sized_zip "$depot_dir/baseq3/pak00.pk3" $PAK00_SIZE
printf '\x04\x00\x00\x00depot-web-pak\n' >"$depot_dir/web.pak"
is "depot missing baseq3/bin.pk3 reports depot=downloading" "$(value depot)" "downloading"
is "depot missing baseq3/bin.pk3 reports depot_binpk3=0" "$(value depot_binpk3)" "0"
depot_err=$(q use depot || true)
ok "depot missing baseq3/bin.pk3 refuses use depot with sv_pure warning" eval '! q use depot && has "$depot_err" "baseq3/bin.pk3"'

sized "$depot_dir/baseq3/bin.pk3" 2048
printf 'PK\003\004' | dd of="$depot_dir/baseq3/bin.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "depot partial baseq3/bin.pk3 missing EOCD reports depot=downloading" "$(value depot)" "downloading"
is "depot partial baseq3/bin.pk3 missing EOCD reports depot_binpk3=0" "$(value depot_binpk3)" "0"
ok "depot partial baseq3/bin.pk3 refuses use depot" eval '! q use depot'

no_bin_out=$(q use depot --no-binpk3 --no-webpak)
ok "use depot --no-binpk3 --no-webpak succeeds with sv_pure 1 warning" eval 'has "$no_bin_out" "sv_pure 1" && [[ ! -e "$store/depot/baseq3/bin.pk3" && ! -e "$store/depot/web.pak" ]]'
is "after use depot --no-binpk3: data_binpk3=0" "$(value data_binpk3)" "0"
q use none >/dev/null
ok "use depot reuses existing depot copy while depot is still downloading" q use depot
is "reused depot copy sets source=depot and ready=1" "$(value source):$(value ready)" "depot:1"
rm -rf "$store/depot" "$store/current"
q use none >/dev/null

sized_zip "$depot_dir/baseq3/bin.pk3" 2048
printf 'x' >"$depot_dir/web.pak.part"
is "depot with .part temp file reports depot=downloading" "$(value depot)" "downloading"
ok "use depot --no-binpk3 still refuses when .part temp file exists" eval '! q use depot --no-binpk3'
rm -f "$depot_dir/web.pak.part"
printf 'x' >"$depot_dir/baseq3/bin.pk3.part"
is "depot with baseq3/.part temp file reports depot=downloading" "$(value depot)" "downloading"
rm -f "$depot_dir/baseq3/bin.pk3.part"

is "complete native Steam depot reports depot=found" "$(value depot)" "found"
is "complete native Steam depot reports depot_binpk3=1" "$(value depot_binpk3)" "1"
is "complete native Steam depot reports depot_binpk3_bytes" "$(value depot_binpk3_bytes)" "2048"
is "live depot is not handed to data_dir before use depot" "$(value data)" ""
ok "use depot --no-webpak clones pak00.pk3 + bin.pk3 without web.pak" q use depot --no-webpak
ok "use depot --no-webpak cloned bin.pk3 and skipped web.pak" eval 'cmp -s "$depot_dir/baseq3/bin.pk3" "$store/depot/baseq3/bin.pk3" && [[ ! -e "$store/depot/web.pak" ]]'
ok "use depot clones pak00.pk3 + bin.pk3 + web.pak from native Steam depot" q use depot
is "after use depot: source=depot" "$(value source)" "depot"
is "after use depot: ready=1" "$(value ready)" "1"
is "after use depot: data_webpak=1" "$(value data_webpak)" "1"
is "after use depot: data_binpk3=1" "$(value data_binpk3)" "1"
is "after use depot: data is store/depot" "$(value data)" "$store/depot"
is "after use depot: source.conf records depot source_path and Steam (macOS)" "$(sed -n 's/^source_path=//p' "$store/source.conf")|$(sed -n 's/^source_label=//p' "$store/source.conf")" "$depot_dir|Steam (macOS)"
is "after use depot: status exposes in_use_path and in_use_label" "$(q status | sed -n 's/^in_use_path=//p')|$(q status | sed -n 's/^in_use_label=//p')" "$depot_dir|Steam (macOS)"
ok "after use depot: current symlink points to depot copy" eval '[[ -L "$store/current" && "$(readlink "$store/current")" == "$store/depot" ]]'
ok "after use depot: bin.pk3 and web.pak cloned into depot copy" eval 'cmp -s "$depot_dir/baseq3/bin.pk3" "$store/depot/baseq3/bin.pk3" && cmp -s "$depot_dir/baseq3/bin.pk3" "$store/current/baseq3/bin.pk3" && cmp -s "$depot_dir/web.pak" "$store/depot/web.pak" && cmp -s "$depot_dir/web.pak" "$store/current/web.pak" && [[ ! -e "$store/depot/baseq3/web.pak" ]]'
ok "status lists bin.pk3 and web.pak after use depot" eval 'has "$(q status)" "pak00.pk3 (+ bin.pk3, web.pak)"'

rm -rf "$QL_WORK/logs"
start_app "$app" >/dev/null
out=$(cat "$QL_WORK/logs/ql-native.log" 2>/dev/null)
ok "checkout launch: QLM_PRESENT=async" line "$out" "QLM_PRESENT=async"
ok "checkout launch: QLM_ONE_ON_ITS_WAY=1" line "$out" "QLM_ONE_ON_ITS_WAY=1"
ok "checkout launch: QLM_STATS unset by default" line "$out" "QLM_STATS="
ok "checkout launch: SDL_VIDEO_MAC_FULLSCREEN_SPACES=1" line "$out" "SDL_SPACES=1"
ok "checkout launch: fs_basepath via current link" line "$out" "cvar:fs_basepath=$store/current"
ok "checkout launch: fs_homepath is checkout home" line "$out" "cvar:fs_homepath=$qln/home"
ok "checkout launch: cl_renderer metal" line "$out" "cvar:cl_renderer=metal"
ok "checkout launch: no hardcoded com_maxfps without QLN_LAUNCH_ARGS" eval '! grep -q "^cvar:com_maxfps=" "$QL_WORK/logs/ql-native.log"'
ok "checkout launch: r_swapInterval 0" line "$out" "cvar:r_swapInterval=0"
ok "checkout launch: r_fullscreen 2 and r_mode -2" eval 'line "$out" "cvar:r_fullscreen=2" && line "$out" "cvar:r_mode=-2"'
ok "checkout launch: APPLAUNCHER_FOLDER points to Contents/MacOS" line "$out" "FOLDER=$app/Contents/MacOS"

rm -rf "$QL_WORK/logs"
start_app "$app" "QLN_LAUNCH_ARGS=+set com_maxfps 125" "MTL_HUD_ENABLED=1" >/dev/null
out=$(cat "$QL_WORK/logs/ql-native.log" 2>/dev/null)
ok "checkout launch: QLN_LAUNCH_ARGS passes com_maxfps 125" line "$out" "cvar:com_maxfps=125"
ok "checkout launch: MTL_HUD_ENABLED passes through" line "$out" "MTL_HUD_ENABLED=1"

handed="$box/handed over"
sized "$handed/ql data/baseq3/pak00.pk3" $PAK00_SIZE
mkdir -p "$handed/my logs"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 \
  "QLN_DATA=$handed/ql data" "QLN_HOME=$handed/my home" "QOM_LOGS=$handed/my logs" \
  "$app/Contents/MacOS/launch" +connect 192.0.2.1:27960 >/dev/null 2>&1
hout=$(cat "$handed/my logs/ql-native.log" 2>/dev/null)
ok "handed over: QLN_DATA wins for fs_basepath" line "$hout" "cvar:fs_basepath=$handed/ql data"
ok "handed over: QLN_HOME wins for fs_homepath" line "$hout" "cvar:fs_homepath=$handed/my home"
ok "handed over: caller args appended last" eval '[[ "$(grep "^=== " "$handed/my logs/ql-native.log" | tail -1)" == *" +set logfile 2 +connect 192.0.2.1:27960" ]]'

mkdir -p "$handed/empty data"
env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 \
  "QLN_DATA=$handed/empty data" "QOM_LOGS=$handed/my logs" \
  "$app/Contents/MacOS/launch" >/dev/null 2>&1
is "handed over empty QLN_DATA falls through to store/current" "$(sed -n 's/^cvar:fs_basepath=//p' "$handed/my logs/ql-native.log" | tail -1)" "$store/current"

rm -rf "$depot_dir" "$store/depot" "$store/current"
q use none >/dev/null

sized "$appbundle_depot/baseq3/pak00.pk3" 1048576
is "Steam.AppBundle partial depot reports depot=downloading" "$(value depot)" "downloading"
is "Steam.AppBundle partial depot reports depot_dir" "$(value depot_dir)" "$appbundle_depot"
sized_zip "$appbundle_depot/baseq3/pak00.pk3" $PAK00_SIZE
sized_zip "$appbundle_depot/baseq3/bin.pk3" 2048
printf '\x04\x00\x00\x00appbundle-web-pak\n' >"$appbundle_depot/web.pak"
is "Steam.AppBundle complete depot reports depot=found" "$(value depot)" "found"
is "Steam.AppBundle complete depot reports depot_dir" "$(value depot_dir)" "$appbundle_depot"
is "empty QLN_STEAM_DEPOT still detects Steam.AppBundle" "$(QLN_STEAM_DEPOT="" value depot_dir)" "$appbundle_depot"
ok "use depot imports from Steam.AppBundle depot when QLN_STEAM_DEPOT is unset" q use depot
is "after Steam.AppBundle use depot: status exposes in_use_path and Steam (macOS)" "$(q status | sed -n 's/^in_use_path=//p')|$(q status | sed -n 's/^in_use_label=//p')" "$appbundle_depot|Steam (macOS)"
ok "after Steam.AppBundle use depot: bin.pk3 and web.pak cloned from Steam.AppBundle" eval 'cmp -s "$appbundle_depot/baseq3/bin.pk3" "$store/depot/baseq3/bin.pk3" && cmp -s "$appbundle_depot/web.pak" "$store/depot/web.pak"'
ok "use folder pointing at Steam.AppBundle depot resolves label to Steam (macOS)" eval 'q use folder "$appbundle_depot" >/dev/null && [[ "$(value in_use_label)" == "Steam (macOS)" ]]'
rm -rf "$store/imported" "$store/depot" "$store/current"
q use none >/dev/null

sized "$depot_dir/baseq3/pak00.pk3" 1048576
is "complete Steam.AppBundle depot beats downloading legacy depot" "$(value depot_dir)" "$appbundle_depot"
sized_zip "$depot_dir/baseq3/pak00.pk3" $PAK00_SIZE
sized_zip "$depot_dir/baseq3/bin.pk3" 2048
touch -t 202601010000 "$appbundle_depot/baseq3/pak00.pk3"
touch -t 202601020000 "$depot_dir/baseq3/pak00.pk3"
is "when both depots are complete, newer legacy mtime wins" "$(value depot_dir)" "$depot_dir"
touch -t 202601030000 "$appbundle_depot/baseq3/pak00.pk3"
is "when both depots are complete, newer Steam.AppBundle mtime wins" "$(value depot_dir)" "$appbundle_depot"
is "explicit QLN_STEAM_DEPOT isolates from host HOME depots" "$(QLN_STEAM_DEPOT="$box/empty-sandbox-depot" q source | sed -n 's/^depot=//p')|$(QLN_STEAM_DEPOT="$box/empty-sandbox-depot" q source | sed -n 's/^depot_dir=//p')" "absent|$box/empty-sandbox-depot"

rm -rf "$appbundle_depot" "$depot_dir" "$store/depot" "$store/current"
q use none >/dev/null

xo_bottle="$HOME/Library/Application Support/CrossOver/Bottles/QuakeSteam"
xo_ql="$xo_bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
xo_manifest="$xo_bottle/drive_c/Program Files (x86)/Steam/steamapps/appmanifest_282440.acf"

sized "$xo_ql/baseq3/pak00.pk3" $PAK00_SIZE
printf '"AppState"\n{\n\t"appid"\t\t"282440"\n\t"StateFlags"\t\t"1026"\n}\n' >"$xo_manifest"
is "CrossOver bottle mid-download (StateFlags=1026): not found" "$(value steam)" "absent"

sized_zip "$xo_ql/baseq3/bin.pk3" 2048
printf '\x04\x00\x00\x00xo-web-pak\n' >"$xo_ql/web.pak"
printf '"AppState"\n{\n\t"appid"\t\t"282440"\n\t"StateFlags"\t\t"4"\n}\n' >"$xo_manifest"
is "CrossOver bottle detected read-only" "$(value steam)" "found"
is "CrossOver bottle steam_dir" "$(value steam_dir)" "$xo_ql"
is "CrossOver bottle_source label" "$(value bottle_source)" "CrossOver (QuakeSteam)"
ok "use steam clones from CrossOver bottle" q use steam
is "after use steam: source=steam" "$(value source)" "steam"
is "after use steam: ready=1" "$(value ready)" "1"
is "after use steam: data_binpk3=1" "$(value data_binpk3)" "1"
is "after use steam: in_use_path and in_use_label record CrossOver bottle" "$(value in_use_path)|$(value in_use_label)" "$xo_ql|CrossOver (QuakeSteam)"
ok "after use steam: bin.pk3 and web.pak cloned from CrossOver bottle" eval 'cmp -s "$xo_ql/baseq3/bin.pk3" "$store/steam/baseq3/bin.pk3" && cmp -s "$xo_ql/web.pak" "$store/steam/web.pak"'

old_ql_bottle="$HOME/Library/Application Support/QL on Mac/bottle"
old_ql="$old_ql_bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
sized "$old_ql/baseq3/pak00.pk3" $PAK00_SIZE
is "previous QL on Mac bottle has clear non-ambiguous bottle_source" "$(value bottle_source)" "Previous QL on Mac install"
rm -rf "$old_ql_bottle"

shared_bottle="$HOME/Library/Application Support/Quakes on Mac/bottle"
shared_ql="$shared_bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
sized "$shared_ql/baseq3/pak00.pk3" $PAK00_SIZE
is "Quakes on Mac bottle takes priority over CrossOver" "$(value steam_dir)" "$shared_ql"
is "Quakes on Mac bottle_source label" "$(value bottle_source)" "Quakes on Mac bottle"

work_ql="$QL_WORK/bottle/drive_c/Program Files (x86)/Steam/steamapps/common/Quake Live"
sized "$work_ql/baseq3/pak00.pk3" $PAK00_SIZE
is "work/bottle takes priority over extra bottles" "$(value steam_dir)" "$work_ql"
ok "zero Wine invocations during depot and bottle discovery" test ! -e "$box/wine.calls"

snap() { find "$store" 2>/dev/null | sort | cksum; cksum <"$store/source.conf" 2>/dev/null; }
was=$(snap)
manual_dir="$box/manual ql data"
sized "$manual_dir/baseq3/pak00.pk3" $PAK00_SIZE
printf '\x04\x00\x00\x00manual-web-pak\n' >"$manual_dir/web.pak"
is "check folder without bin.pk3: ok with folder_webpak=1 folder_binpk3=0 and sv_pure warning" "$(q check folder "$manual_dir" | tr '\n' '|')" "folder=$manual_dir|folder_state=ok|folder_message=pak00.pk3 found (no baseq3/bin.pk3; sv_pure 1 public servers require it).|folder_webpak=1|folder_binpk3=0|"
sized "$manual_dir/baseq3/bin.pk3" 512
printf 'PK\003\004' | dd of="$manual_dir/baseq3/bin.pk3" bs=1 count=4 conv=notrunc 2>/dev/null
is "check folder with partial bin.pk3: folder_binpk3=0" "$(q check folder "$manual_dir" | sed -n 's/^folder_binpk3=//p')" "0"
corrupt_out=$(q use folder "$manual_dir")
ok "use folder with partial bin.pk3 warns and skips corrupt bin.pk3" eval 'has "$corrupt_out" "ignoring incomplete baseq3/bin.pk3" && [[ ! -e "$store/imported/baseq3/bin.pk3" ]]'
is "use folder with partial bin.pk3: data_binpk3=0" "$(value data_binpk3)" "0"
rm -rf "$store/imported" "$store/current"
q use none >/dev/null
q use steam >/dev/null
was=$(snap)

sized_zip "$manual_dir/baseq3/bin.pk3" 2048
is "check folder with bin.pk3: layout ok with folder_webpak=1 folder_binpk3=1" "$(q check folder "$manual_dir" | tr '\n' '|')" "folder=$manual_dir|folder_state=ok|folder_message=pak00.pk3 and bin.pk3 found.|folder_webpak=1|folder_binpk3=1|"
is "check folder: baseq3 dir itself ok with folder_binpk3=1" "$(q check folder "$manual_dir/baseq3" | sed -n 's/^folder_binpk3=//p')" "1"
is "check folder: direct pak00.pk3 file path ok with folder_binpk3=1" "$(q check folder "$manual_dir/baseq3/pak00.pk3" | sed -n 's/^folder_binpk3=//p')" "1"
sized "$box/wrong size/baseq3/pak00.pk3" 4096
is "check folder: wrong-size pak00.pk3 rejected" "$(q check folder "$box/wrong size" | sed -n 's/^folder_state=//p')" "missing"
is "check folder: direct file inside store copy refused" "$(q check folder "$store/steam/baseq3/pak00.pk3" | sed -n 's/^folder_message=//p')" "That folder is the copy already made."
is "check folder left store completely untouched" "$(snap)" "$was"

ok "use folder accepts direct pak00.pk3 file path" q use folder "$manual_dir/baseq3/pak00.pk3"
is "use folder direct file: source=folder" "$(value source)" "folder"
is "use folder direct file: ready=1" "$(value ready)" "1"
is "use folder direct file: data_binpk3=1" "$(value data_binpk3)" "1"
is "use folder direct file: data is store/imported" "$(value data)" "$store/imported"
is "use folder direct file: in_use_path normalizes to parent Quake Live dir" "$(value in_use_path)|$(value in_use_label)" "$manual_dir|Existing Quake Live folder"
ok "use folder direct file: copies sibling bin.pk3 and web.pak" eval 'cmp -s "$manual_dir/baseq3/bin.pk3" "$store/imported/baseq3/bin.pk3" && cmp -s "$manual_dir/web.pak" "$store/imported/web.pak" && [[ ! -e "$store/imported/baseq3/web.pak" ]]'
ok "use folder pointing inside CrossOver bottle gets friendly label" eval 'q use folder "$xo_ql" >/dev/null && [[ "$(value in_use_label)" == "CrossOver (QuakeSteam)" ]]'
manual_nobin="$box/manual no bin"
sized "$manual_nobin/baseq3/pak00.pk3" $PAK00_SIZE
nobin_folder_out=$(q use folder "$manual_nobin")
ok "use folder without bin.pk3 succeeds with sv_pure 1 warning" eval 'has "$nobin_folder_out" "sv_pure 1" && [[ ! -e "$store/imported/baseq3/bin.pk3" ]]'
is "use folder without bin.pk3: data_binpk3=0" "$(value data_binpk3)" "0"
ok "use folder restores bin.pk3 from manual_dir" q use folder "$manual_dir/baseq3/pak00.pk3"
ok "use folder refuses wrong-size pak00.pk3 and keeps previous source" eval '! q use folder "$box/wrong size" && [[ "$(value source)" == folder && "$(value ready)" == 1 ]]'
ok "use none clears choice and removes current link" eval 'q use none && [[ "$(value source)" == "" && "$(value ready)" == 0 && ! -L "$store/current" && -f "$store/imported/baseq3/pak00.pk3" ]]'

ship="$box/ship/QuakeLive.app"
ok "shared bundle-conf succeeds" eval 'QLN_BUNDLE=shared QLN_APP="$ship" q bundle-conf'
sconf="$ship/Contents/Resources/launcher.conf"
splist="$ship/Contents/Info.plist"
ok "shared bundle: zero build-host paths in launcher.conf and Info.plist" eval '! grep -q -F -e "$box" -e "$repo" -e "$HOME" "$sconf" "$splist"'
is "shared Info.plist CFBundleIconFile" "$(pl CFBundleIconFile "$splist")" "AppIcon"
is "shared Info.plist CFBundleIconName" "$(pl CFBundleIconName "$splist")" "AppIcon"
ok "shared bundle: defaults use shared Quakes on Mac paths under \${HOME}" eval '
  grep -q -F -x "env QLN_WORK=\${HOME}/Library/Application Support/Quakes on Mac/games/quakelive" "$sconf" &&
  grep -q -F -x "env QL_WORK=\${HOME}/Library/Application Support/Quakes on Mac" "$sconf" &&
  grep -q -F -x "env QL_DOWNLOADS=\${HOME}/Library/Caches/Quakes on Mac/downloads" "$sconf" &&
  grep -q -F -x "env QOM_LOGS=\${HOME}/Library/Logs/Quakes on Mac" "$sconf" &&
  grep -q -F -x "env QLN_STORE=\${QLN_WORK}/data" "$sconf" &&
  grep -q -F -x "env QLN_HOME=\${QLN_WORK}/home" "$sconf"'
install_standin "$ship"

fake="$box/shared user"
slib="$fake/Library/Application Support/Quakes on Mac/games/quakelive"
slog="$fake/Library/Logs/Quakes on Mac/ql-native.log"
out=$(env -i PATH="$PATH" HOME="$fake" APPLAUNCHER_NO_ALERT=1 "$ship/Contents/MacOS/launch" 2>&1); code=$?
ok "shared bundle with no pak00.pk3: refuses to start" eval '(( code == 1 )) && has "$out" "None of the game'\''s folders has baseq3/pak00.pk3."'

sized "$slib/data/depot/baseq3/pak00.pk3" $PAK00_SIZE
ln -s "$slib/data/depot" "$slib/data/current"
mv "$box/ship" "$box/moved ship"
moved="$box/moved ship/QuakeLive.app"
env -i PATH="$PATH" HOME="$fake" APPLAUNCHER_NO_ALERT=1 "$moved/Contents/MacOS/launch" >/dev/null 2>&1
sout=$(cat "$slog" 2>/dev/null)
ok "relocated shared bundle: fs_basepath resolves to shared store/current" line "$sout" "cvar:fs_basepath=$slib/data/current"
ok "relocated shared bundle: fs_homepath resolves to shared home" line "$sout" "cvar:fs_homepath=$slib/home"
ok "relocated shared bundle: cl_renderer metal" line "$sout" "cvar:cl_renderer=metal"
ok "relocated shared bundle: APPLAUNCHER_FOLDER tracks moved bundle" line "$sout" "FOLDER=$moved/Contents/MacOS"

fs="$box/firststart build"
mkdir -p "$fs/Resources/Fonts" "$fs/Resources/Art"
print x >"$fs/Resources/Fonts/BarlowCondensed.ttf"
print x >"$fs/Resources/Art/ql-background.jpg"
print x >"$fs/Resources/Art/ql-logo.png"
print x >"$fs/Resources/Art/ql-steam-logo.png"
print x >"$fs/Resources/Art/q1-steam-logo.png"
print x >"$fs/Resources/Art/q2-steam-logo.png"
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
  print -r -- "window: before ready=$("$script" source | sed -n 's/^ready=//p') store=$QLN_STORE"
} >>"$WINDOW_SAYS"
if [[ -n "${STANDIN_IMPORT:-}" ]]; then
  "$script" use folder "$STANDIN_IMPORT" >/dev/null 2>&1 || { print -r -- "window: import failed" >>"$WINDOW_SAYS"; exit 1; }
  print -r -- "window: after ready=$("$script" source | sed -n 's/^ready=//p') source=$("$script" source | sed -n 's/^source=//p')" >>"$WINDOW_SAYS"
  APPLAUNCHER_PLAY=1 exec "$APPLAUNCHER_EXECUTABLE" "$@"
fi
if [[ -n "${STANDIN_PLAY:-}" ]]; then
  APPLAUNCHER_PLAY=1 MTL_HUD_ENABLED="${STANDIN_HUD:-}" QLN_LAUNCH_ARGS="${STANDIN_LAUNCH_ARGS:-}" exec "$APPLAUNCHER_EXECUTABLE" "$@"
fi
exit 0
WINDOW
chmod +x "$fs/FirstStart"

ok "bundle-window refuses when QLN_FIRSTSTART=0 and creates nothing" eval '! QLN_FIRSTSTART=0 q bundle-window "$box/no-win.app" && [[ ! -e "$box/no-win.app" ]]'
bw="$box/bw-only/QuakeLive.app"
ok "bundle-window stages FirstStart, exact ql art pair, and ql-native.zsh" eval 'QLN_FIRSTSTART="$fs" q bundle-window "$bw" && [[ -x "$bw/Contents/MacOS/FirstStart" && -f "$bw/Contents/Resources/Art/ql-background.jpg" && -f "$bw/Contents/Resources/Art/ql-logo.png" && "$(ls -1 "$bw/Contents/Resources/Art" | LC_ALL=C sort | tr "\n" ",")" == "ql-background.jpg,ql-logo.png," && -f "$bw/Contents/Resources/first-start.conf" && -f "$bw/Contents/Resources/scripts/ql-native.zsh" && "$(ls -1 "$bw/Contents/Resources/scripts" | LC_ALL=C sort | tr "\n" ",")" == "common.zsh,ql-native.zsh," ]]'
ok "bundle_stamp invalidates when ql-background.jpg changes" eval '
  stamp_dir="$box/stamp-test"
  mkdir -p "$stamp_dir/app/Resources/Art" "$stamp_dir/scripts" "$stamp_dir/release/AppIcon.icon" "$stamp_dir/sdl/lib" "$stamp_dir/app.app/Contents/Resources" "$stamp_dir/app.app/Contents/_CodeSignature"
  print -r -- bg >"$stamp_dir/app/Resources/Art/ql-background.jpg"
  print -r -- logo >"$stamp_dir/app/Resources/Art/ql-logo.png"
  print -r -- script >"$stamp_dir/scripts/ql-native.zsh"
  print -r -- conf >"$stamp_dir/app.app/Contents/Resources/launcher.conf"
  print -r -- sig >"$stamp_dir/app.app/Contents/_CodeSignature/CodeResources"
  stamp_fn() {
    zsh -c "
      set -euo pipefail
      ROOT=\"\$1\"; SHARED=\"\$2\"
      QLN_SDL=\"\$1/sdl\"; QLN_APP=\"\$1/app.app\"; QLN_APP_RES=\"\$1/app.app/Contents/Resources\"
      QLN_BUNDLE=shared; QLN_RELEASE=0; QLN_BUNDLE_NAME=\"Quake Live Native\"; QLN_BUNDLE_ID=cz.jandrly.quakeliveonmac; QLN_APP_VERSION=1.0.0
      MACOSX_DEPLOYMENT_TARGET=15.0; QLN_SIGN_IDENTITY=-; QLN_FIRSTSTART=\"\"; QLN_FEED_URL=\"\"; QLN_ED_PUBLIC_KEY=\"\"
      eval \"\$(sed -n \"/^bundle_stamp() {$/,/^}$/p\" \"$here/ql-native.zsh\")\"
      bundle_stamp
    " _ "$stamp_dir" "$shared"
  }
  s1=$(stamp_fn)
  print -n "x" >>"$stamp_dir/app/Resources/Art/ql-background.jpg"
  s2=$(stamp_fn)
  [[ -n "$s1" && -n "$s2" && "$s1" != "$s2" ]]'
ok "invalid QLN_BUNDLE value is refused" eval '! QLN_BUNDLE=bogus QLN_APP="$box/bogus.app" q bundle-conf'

pk="$box/pack/QuakeLive.app"
ok "pack bundle-conf succeeds" eval 'env -u QLN_BUNDLE_ID QLN_BUNDLE=pack QLN_FIRSTSTART="$fs" QLN_FEED_URL=https://example.invalid/appcast.xml QLN_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== QLN_APP="$pk" "$here/ql-native.zsh" bundle-conf'
is "pack bundle has own identifier" "$(pl CFBundleIdentifier "$pk/Contents/Info.plist")" "cz.jandrly.quakeonmac.quakelive.pack"
is "pack bundle asks for macOS 15.0" "$(pl LSMinimumSystemVersion "$pk/Contents/Info.plist")" "15.0"
ok "pack bundle has no FirstStart, no scripts, no window/gate/daily/Sparkle" eval '
  [[ ! -e "$pk/Contents/MacOS/FirstStart" && ! -e "$pk/Contents/Resources/first-start.conf" && ! -e "$pk/Contents/Resources/scripts" ]] &&
  ! grep -q -E "^(window|gate|window-if|daily) " "$pk/Contents/Resources/launcher.conf" &&
  ! grep -q "SUFeedURL" "$pk/Contents/Info.plist"'

win="$box/with window/QuakeLive.app"
ok "shared bundle with FirstStart" eval 'QLN_BUNDLE=shared QLN_FIRSTSTART="$fs" QLN_APP="$win" q bundle-conf'
wres="$win/Contents/Resources"
ok "FirstStart staged with Fonts and exact ql art pair (no stale or other-game art)" eval '
  [[ -x "$win/Contents/MacOS/FirstStart" && -f "$wres/Fonts/BarlowCondensed.ttf" &&
     -f "$wres/Art/ql-background.jpg" && -f "$wres/Art/ql-logo.png" &&
     "$(ls -1 "$wres/Art" | LC_ALL=C sort | tr "\n" ",")" == "ql-background.jpg,ql-logo.png," ]]'
is "first-start.conf content" "$(tr '\n' '|' <"$wres/first-start.conf")" "game=quakelive|script=scripts/ql-native.zsh|"
ok "bundle carries only ql-native.zsh and common.zsh matching repo" eval 'cmp -s "$here/ql-native.zsh" "$wres/scripts/ql-native.zsh" && cmp -s "$shared/scripts/common.zsh" "$wres/scripts/common.zsh" && [[ "$(ls -1 "$wres/scripts" | LC_ALL=C sort | tr "\n" ",")" == "common.zsh,ql-native.zsh," ]]'
is "with FirstStart, LSMinimumSystemVersion is 15.0" "$(pl LSMinimumSystemVersion "$win/Contents/Info.plist")" "15.0"
ok "launcher.conf has window FirstStart, env APPLAUNCHER_WINDOW=1, no gate, no QLM_STATS, and args-env QLN_LAUNCH_ARGS" eval '
  grep -q -F -x "window FirstStart" "$wres/launcher.conf" &&
  grep -q -F -x "env APPLAUNCHER_WINDOW=1" "$wres/launcher.conf" &&
  ! grep -q "^gate " "$wres/launcher.conf" &&
  ! grep -q "QLM_STATS" "$wres/launcher.conf" &&
  ! grep -q "com_maxfps" "$wres/launcher.conf" &&
  grep -q -F -x "args-env QLN_LAUNCH_ARGS" "$wres/launcher.conf"'
ok "shared bundle with FirstStart has zero build-host paths" eval '! grep -q -F -e "$box" -e "$repo" -e "$HOME" "$wres/launcher.conf" "$wres/first-start.conf" "$win/Contents/Info.plist"'
install_standin "$win"

first_home="$box/first home"
flib="$first_home/Library/Application Support/Quakes on Mac/games/quakelive"
flog="$first_home/Library/Logs/Quakes on Mac/ql-native.log"
mkdir -p "$first_home"
wsays="$box/window.says"
: >"$wsays"
wrun() {
  local -a e=() a=()
  while (( $# )) && [[ "$1" != -- ]]; do e+=("$1"); shift; done
  (( $# )) && shift
  a=("$@")
  env -i PATH="$PATH" HOME="$first_home" APPLAUNCHER_NO_ALERT=1 WINDOW_SAYS="$wsays" "${e[@]}" "$win/Contents/MacOS/launch" "${a[@]}"
}

wrun >/dev/null 2>&1
is "no pak00.pk3: applauncher opened FirstStart with user HOME" "$(sed -n 1p "$wsays")" "window: game=quakelive home=$first_home launcher=$win/Contents/MacOS/launch"
is "FirstStart ran bundled script: ready=0 in shared store" "$(sed -n 2p "$wsays")" "window: before ready=0 store=$flib/data"
ok "no pak00.pk3: stand-in game did not run" eval '! grep -q "^cvar:fs_basepath=" "$flog" 2>/dev/null'

: >"$wsays"
wrun "STANDIN_IMPORT=$manual_dir" -- +connect 198.51.100.7:27960 >/dev/null 2>&1
is "FirstStart import via bundled script succeeded" "$(sed -n 3p "$wsays")" "window: after ready=1 source=folder"
fout=$(cat "$flog" 2>/dev/null)
ok "handover: game launched on imported data/current" line "$fout" "cvar:fs_basepath=$flib/data/current"
ok "handover: caller args preserved across FirstStart exec" eval '[[ "$(grep "^=== " "$flog" | tail -1)" == *" +connect 198.51.100.7:27960" ]]'
ok "handover: pak00.pk3, bin.pk3 and web.pak copied into user shared store" eval '[[ -f "$flib/data/imported/baseq3/pak00.pk3" ]] && cmp -s "$manual_dir/baseq3/bin.pk3" "$flib/data/imported/baseq3/bin.pk3" && cmp -s "$manual_dir/web.pak" "$flib/data/imported/web.pak" && cmp -s "$manual_dir/web.pak" "$flib/data/current/web.pak"'

: >"$wsays"
wrun >/dev/null 2>&1
ok "next launch with ready data still enters FirstStart (no gate)" eval '[[ -s "$wsays" ]] && grep -q "before ready=1" "$wsays"'

: >"$wsays"
rm -f "$flog"
wrun STANDIN_PLAY=1 STANDIN_HUD=1 "STANDIN_LAUNCH_ARGS=+set com_maxfps 250" >/dev/null 2>&1
fout=$(cat "$flog" 2>/dev/null)
ok "FirstStart handover passes MTL_HUD_ENABLED and QLN_LAUNCH_ARGS to game" eval 'line "$fout" "MTL_HUD_ENABLED=1" && line "$fout" "cvar:com_maxfps=250" && line "$fout" "QLM_STATS="'

rm -f "$flib/data/current"
: >"$wsays"
wrun >/dev/null 2>&1
ok "missing current symlink opens FirstStart with ready=0" eval '[[ -s "$wsays" ]] && grep -q "before ready=0" "$wsays"'
ln -s "$flib/data/imported" "$flib/data/current"

: >"$wsays"
env -i PATH="$PATH" HOME="$box/other empty home" APPLAUNCHER_NO_ALERT=1 APPLAUNCHER_PLAY=1 WINDOW_SAYS="$wsays" \
  "QLN_DATA=$manual_dir" "QLN_HOME=$box/other home" "QOM_LOGS=$box/other logs" \
  "$win/Contents/MacOS/launch" >/dev/null 2>&1
ok "APPLAUNCHER_PLAY=1 with QLN_DATA bypasses FirstStart and launches game" eval '[[ ! -s "$wsays" ]] && grep -q "cvar:fs_basepath=$manual_dir" "$box/other logs/ql-native.log"'

mkdir -p "$win/Contents/Frameworks/Sparkle.framework"
ok "re-running bundle-conf with QLN_FIRSTSTART=0 removes FirstStart and Frameworks" eval 'QLN_BUNDLE=shared QLN_FIRSTSTART=0 QLN_APP="$win" q bundle-conf && [[ ! -e "$win/Contents/MacOS/FirstStart" && ! -e "$win/Contents/Frameworks" && ! -e "$wres/first-start.conf" && ! -e "$wres/scripts" ]] && ! grep -q "^window " "$wres/launcher.conf"'

A="$box/the app/Quake Live Native.app"
ac="$A/Contents"
appq() { env -u QLN_BUNDLE_ID -u QLN_BUNDLE_NAME QLN_BUNDLE=app QLN_FIRSTSTART="$fs" "$@" "$here/ql-native.zsh" bundle-conf; }
ok "standalone app bundle with Sparkle feed" appq QLN_APP="$A" QLN_APP_VERSION=0.2.0 \
  QLN_FEED_URL=https://example.invalid/releases/latest/download/appcast.xml \
  QLN_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA==
is "app CFBundleName" "$(pl CFBundleName "$ac/Info.plist")" "Quake Live Native"
is "app CFBundleIdentifier" "$(pl CFBundleIdentifier "$ac/Info.plist")" "cz.jandrly.quakeliveonmac"
is "app CFBundleIconFile" "$(pl CFBundleIconFile "$ac/Info.plist")" "AppIcon"
is "app CFBundleIconName" "$(pl CFBundleIconName "$ac/Info.plist")" "AppIcon"
is "app version in both Info.plist keys" "$(pl CFBundleShortVersionString "$ac/Info.plist") $(pl CFBundleVersion "$ac/Info.plist")" "0.2.0 0.2.0"
is "app Sparkle SUFeedURL and SUPublicEDKey" "$(pl SUFeedURL "$ac/Info.plist") $(pl SUPublicEDKey "$ac/Info.plist")" "https://example.invalid/releases/latest/download/appcast.xml AAAAC3NzaC1lZDI1NTE5AAAAIA=="
is "app LSMinimumSystemVersion" "$(pl LSMinimumSystemVersion "$ac/Info.plist")" "15.0"
ok "app copyright mentions renderermtl and not glmt" eval 'grep -q "renderermtl" "$ac/Info.plist" && ! grep -q "glmt" "$ac/Info.plist"'
ok "app Sparkle automatic checks/installs are false, verification true" eval '
  grep -q "<key>SUEnableAutomaticChecks</key><false/>" "$ac/Info.plist" &&
  grep -q "<key>SUVerifyUpdateBeforeExtraction</key><true/>" "$ac/Info.plist" &&
  grep -q "<key>SUAllowsAutomaticUpdates</key><false/>" "$ac/Info.plist" &&
  grep -q "<key>SUAutomaticallyUpdate</key><false/>" "$ac/Info.plist"'
ok "app launcher.conf has env/window-if/daily/before update directives in order" eval '
  [[ "$(grep -E "^(env QOM_UPDATE_AVAILABLE=|window-if |daily |before )" "$ac/Resources/launcher.conf" | cut -d" " -f1 | tr "\n" " ")" == "env window-if daily before " ]] &&
  grep -q -F -x "env QOM_UPDATE_AVAILABLE=\${HOME}/Library/Caches/Quakes on Mac/updates/quakelive-native.available" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "window-if \${QOM_UPDATE_AVAILABLE}" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "daily \${HOME}/Library/Caches/Quakes on Mac/updates/quakelive-native.checked|FirstStart --check-updates" "$ac/Resources/launcher.conf" &&
  grep -q -F -x "before \${APPLAUNCHER_FOLDER}/../Resources/scripts/ql-native.zsh|daily-check|\${HOME}/Library/Caches/Quakes on Mac/updates/quakelive-native.checked|\${APPLAUNCHER_FOLDER}/FirstStart" "$ac/Resources/launcher.conf"'
ok "app bundle has zero build-host paths" eval '! grep -q -F -e "$box" -e "$repo" -e "$HOME" "$ac/Resources/launcher.conf" "$ac/Resources/first-start.conf" "$ac/Info.plist"'
ok "app rejects invalid QLN_APP_VERSION" eval '! appq QLN_APP="$box/bad/Bad.app" QLN_APP_VERSION=notaversion'
ok "app rejects feed without public key" eval '! appq QLN_APP="$box/bad/Bad.app" QLN_FEED_URL=https://example.invalid/appcast.xml'
ok "app rejects non-https feed URL" eval '! appq QLN_APP="$box/bad/Bad.app" QLN_FEED_URL=http://example.invalid/appcast.xml QLN_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA=='
ok "feed without FirstStart is refused" eval '! QLN_BUNDLE=shared QLN_FIRSTSTART=0 QLN_APP="$box/bad/NoFS.app" QLN_FEED_URL=https://example.invalid/appcast.xml QLN_ED_PUBLIC_KEY=AAAAC3NzaC1lZDI1NTE5AAAAIA== q bundle-conf'
ok "app without feed omits Sparkle keys and daily/window-if/before" eval 'appq QLN_APP="$box/nofeed/QLN.app" && ! grep -q "SUFeedURL" "$box/nofeed/QLN.app/Contents/Info.plist" && ! grep -q -E "^(window-if|daily|before) " "$box/nofeed/QLN.app/Contents/Resources/launcher.conf"'
ok "app default destination is work/ql-native/dist/Quake Live Native.app" eval 'appq && [[ -f "$qln/dist/Quake Live Native.app/Contents/Info.plist" ]]'
rm -rf "$qln/dist"

install_standin "$A"
upd="$first_home/Library/Caches/Quakes on Mac/updates"
rm -rf "$upd" "$wsays" "$wsays.check" "$wsays.for"
arun() { env -i PATH="$PATH" HOME="$first_home" APPLAUNCHER_NO_ALERT=1 WINDOW_SAYS="$wsays" "$@" "$ac/MacOS/launch" >/dev/null 2>&1; }
arun STANDIN_PLAY=1 APPLAUNCHER_DAILY_NOW=1 STANDIN_UPDATE=0.3.0
for i in {1..40}; do [[ -f "$upd/quakelive-native.available" ]] && break; sleep 0.1; done
ok "daily check runs on real FirstStart->Play handover, writes stamp and update marker" eval '[[ -f "$upd/quakelive-native.checked" && "$(<"$upd/quakelive-native.available")" == "0.3.0" ]]'
is "daily check ran with user HOME and marker path" "$(tail -1 "$wsays.check" 2>/dev/null)" "check: marker=$upd/quakelive-native.available home=$first_home"
: >"$wsays"
arun APPLAUNCHER_NO_DAILY=1
is "next start with update marker brings FirstStart with APPLAUNCHER_WINDOW_IF" "$(tail -1 "$wsays.for" 2>/dev/null)" "window: for=$upd/quakelive-native.available"
ok "applauncher unlinked update marker so offer shows once" test ! -e "$upd/quakelive-native.available"
: >"$wsays"
: >"$wsays.check"
arun STANDIN_PLAY=1 STANDIN_UPDATE=0.4.0
sleep 0.2
ok "daily check skips re-running within 24 hours of stamp" eval '[[ ! -s "$wsays.check" && ! -e "$upd/quakelive-native.available" ]]'
: >"$wsays"
arun APPLAUNCHER_PLAY=1 APPLAUNCHER_NO_DAILY=1
ok "APPLAUNCHER_PLAY=1 goes straight to game" eval '[[ ! -s "$wsays" ]]'

mkdir -p "$box/no-runtimes"
for t in perl python3 python; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/runtime.calls" >"$box/no-runtimes/$t"
  chmod +x "$box/no-runtimes/$t"
done

sized_zip "$depot_dir/baseq3/pak00.pk3" $PAK00_SIZE
sized_zip "$depot_dir/baseq3/bin.pk3" 2048
printf '\x04\x00\x00\x00depot-web-pak\n' >"$depot_dir/web.pak"

if (( portable )); then
steam_ql_box="$box/steam ql sandbox"
cfg_old="$steam_ql_box/10000000000000001/baseq3"
cfg_new="$steam_ql_box/10000000000000002/baseq3"
mkdir -p "$cfg_old" "$cfg_new/ui"
cat >"$cfg_old/qzconfig.cfg" <<'CFG'
seta name "OldProfile"
seta sensitivity "1.1"
CFG
cat >"$cfg_new/qzconfig.cfg" <<'CFG'
seta name "RealPlayer"
seta sensitivity "2.75"
seta cg_fov "110"
seta cg_drawCrosshair "2"
seta s_volume "0.4"
seta com_maxfps "250"
seta cl_renderer "opengl1"
seta r_lastValidRenderer "glmt (OpenGL on Metal)"
seta r_glDriver "opengl32"
seta com_glmtConfigVersion "1"
seta r_vbo "0"
bind SPACE "+moveup"
bind MOUSE1 "+attack"
CFG
cat >"$cfg_new/repconfig.cfg" <<'CFG'
seta r_gl_vendor "glmt"
seta r_gl_renderer "glmt (OpenGL on Metal)"
seta cg_zoomfov "55"
CFG
cat >"$cfg_new/autoexec.cfg" <<'CFG'
exec mybinds.cfg
seta cg_crosshairSize "24"
CFG
cat >"$cfg_new/mybinds.cfg" <<'CFG'
bind e "weapon 7"
CFG
printf 'hud-menu-ok\n' >"$cfg_new/ui/custom.menu"
touch -t 202501010000 "$cfg_old/qzconfig.cfg"
touch -t 202601010000 "$cfg_new/qzconfig.cfg"

is "config discovery: home_config_present is no initially" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^home_config_present=//p')" "no"
is "config discovery: home_config_dir points to QLN_HOME/baseq3" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^home_config_dir=//p')" "$qln/home/baseq3"
is "config discovery: picks newest steamid64/baseq3" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^detected_config_dir=//p')" "$cfg_new"
is "config discovery: detected_config_label is Steam (macOS)" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^detected_config_label=//p')" "Steam (macOS)"
is "config discovery: detected_config_count counts all 4 cfg files" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^detected_config_count=//p')" "4"
is "config discovery: imported_config_from is empty before import" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^imported_config_from=//p')" ""

mkdir -p "$qln/home/baseq3"
printf 'seta name "ExistingKeepMe"\n' >"$qln/home/baseq3/qzconfig.cfg"
touch -t 202612010000 "$qln/home/baseq3/qzconfig.cfg"
is "config discovery: skips QLN_HOME/baseq3 even when newer" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^detected_config_dir=//p')" "$cfg_new"
ok "use folder with QLN_IMPORT_CONFIG=1 never overwrites existing qzconfig.cfg" eval 'QLN_STEAM_QL_DIR="$steam_ql_box" QLN_IMPORT_CONFIG=1 q use folder "$manual_dir" >/dev/null && grep -qF "ExistingKeepMe" "$qln/home/baseq3/qzconfig.cfg"'
rm -rf "$qln/home/baseq3" "$qln/config.conf"
ok "use folder with QLN_IMPORT_CONFIG=1 imports when home_config_present=no" eval 'QLN_STEAM_QL_DIR="$steam_ql_box" QLN_IMPORT_CONFIG=1 q use folder "$manual_dir" >/dev/null && grep -qF "seta sensitivity \"2.75\"" "$qln/home/baseq3/qzconfig.cfg"'
rm -rf "$qln/home/baseq3" "$qln/config.conf"

xo_cfg="$xo_ql/10000000000000099/baseq3"
mkdir -p "$xo_cfg"
printf 'seta name "BottlePlayer"\nseta sensitivity "3.1"\n' >"$xo_cfg/qzconfig.cfg"
is "config discovery: falls back to CrossOver bottle when Steam macOS dir has none" "$(QLN_STEAM_QL_DIR="" q status | sed -n 's/^detected_config_dir=//p')|$(QLN_STEAM_QL_DIR="" q status | sed -n 's/^detected_config_label=//p')" "$xo_cfg|CrossOver (QuakeSteam)"
ok "import-config accepts explicit directory argument" eval 'q import-config "$cfg_old" >/dev/null && grep -qF "OldProfile" "$qln/home/baseq3/qzconfig.cfg"'
ok "import-config refuses while ioquakelive is running" eval '
  out=$(QLN_HOME="$qln/home" zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    ioql_running() { return 0; }
    eval \"\$(sed -n \"/^import_config()/,/^}/p\" \"$here/ql-native.zsh\")\"
    import_config \"$cfg_old\"
  " 2>&1 || true)
  has "$out" "Quake Live is running"'
rm -rf "$qln/home/baseq3" "$qln/config.conf" "$xo_cfg"

mkdir -p "$qln/home/baseq3/ui"
print old >"$qln/home/baseq3/qzconfig.cfg"
print menu >"$qln/home/baseq3/ui/custom.menu"
printf '#!/bin/sh\necho 2026-12-12-123456\n' >"$box/no-runtimes/date"
chmod +x "$box/no-runtimes/date"
mkdir -p "$box/blocked"
touch "$box/blocked/backups"
ok "import-config leaves existing files intact when backups cannot be created" eval '
  ! QLN_WORK="$box/blocked" QLN_HOME="$qln/home" q import-config "$cfg_new" &&
  grep -qx old "$qln/home/baseq3/qzconfig.cfg" && grep -qx menu "$qln/home/baseq3/ui/custom.menu"'
backup="$qln/backups/config-2026-12-12-123456"
mkdir -p "$backup"
print keep >"$backup/qzconfig.cfg"
imp_out=$(PATH="$box/no-runtimes:$PATH" QLN_STEAM_QL_DIR="$steam_ql_box" q import-config)
ok "import-config preserves previous backups and saves original config and UI before replacement" eval '
  grep -qx keep "$backup/qzconfig.cfg" &&
  grep -qx old "$backup-1/qzconfig.cfg" &&
  grep -qx menu "$backup-1/ui/custom.menu" &&
  has "$imp_out" "$backup-1"'
ok "import-config auto-imports newest config and prints count line" eval 'has "$imp_out" "imported 4 config file(s) from $cfg_new"'
ok "import-config preserved binds, gameplay cvars, custom cfgs, and ui/" eval '
  grep -qF "seta sensitivity \"2.75\"" "$qln/home/baseq3/qzconfig.cfg" &&
  grep -qF "seta cg_fov \"110\"" "$qln/home/baseq3/qzconfig.cfg" &&
  grep -qF "bind SPACE \"+moveup\"" "$qln/home/baseq3/qzconfig.cfg" &&
  grep -qF "seta cg_zoomfov \"55\"" "$qln/home/baseq3/repconfig.cfg" &&
  cmp -s "$cfg_new/autoexec.cfg" "$qln/home/baseq3/autoexec.cfg" &&
  cmp -s "$cfg_new/mybinds.cfg" "$qln/home/baseq3/mybinds.cfg" &&
  cmp -s "$cfg_new/ui/custom.menu" "$qln/home/baseq3/ui/custom.menu"'
ok "import-config stripped legacy glmt/OpenGL renderer keys" eval '
  ! grep -qE "^seta (cl_renderer|r_lastValidRenderer|r_glDriver|com_glmtConfigVersion|r_vbo) " "$qln/home/baseq3/qzconfig.cfg" &&
  ! grep -qE "^seta (r_gl_vendor|r_gl_renderer) " "$qln/home/baseq3/repconfig.cfg"'
is "after import-config: home_config_present is yes" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^home_config_present=//p')" "yes"
is "after import-config: config.conf records config_source" "$(sed -n 's/^config_source=//p' "$qln/config.conf")" "$cfg_new"
is "after import-config: status reports imported_config_from" "$(QLN_STEAM_QL_DIR="$steam_ql_box" q status | sed -n 's/^imported_config_from=//p')" "$cfg_new"

starter="$qln/home/baseq3"
print 'set CG_FOV 95' >>"$starter/qzconfig.cfg"
printf '%s\n' 'cg_forceEnemySkin sport' 'cg_fov 85' 'bind x "+attack"' >"$starter/autoexec.cfg"
print 'seta com_maxfps "125"' >>"$starter/repconfig.cfg"
for f in qzconfig.cfg autoexec.cfg repconfig.cfg; do cp "$starter/$f" "$box/$f"; done
ok "Starter Config refuses a failed backup without changing settings" eval '
  ! QLN_WORK="$box/blocked" QLN_HOME="$qln/home" q apply-defaults &&
  cmp "$box/qzconfig.cfg" "$starter/qzconfig.cfg" &&
  cmp "$box/autoexec.cfg" "$starter/autoexec.cfg"'
ok "Starter Config backs up all three files and preserves binds and sensitivity across repeat applications" eval '
  PATH="$box/no-runtimes:$PATH" q apply-defaults &&
  cmp "$box/qzconfig.cfg" "$backup-2/qzconfig.cfg" &&
  cmp "$box/autoexec.cfg" "$backup-2/autoexec.cfg" &&
  cmp "$box/repconfig.cfg" "$backup-2/repconfig.cfg" &&
  PATH="$box/no-runtimes:$PATH" q apply-defaults &&
  cmp "$backup-3/qzconfig.cfg" "$starter/qzconfig.cfg" &&
  [[ $(grep -ic cg_fov "$starter/qzconfig.cfg") == 1 ]] &&
  grep -qxF "seta sensitivity \"2.75\"" "$starter/qzconfig.cfg" &&
  grep -qxF "bind x \"+attack\"" "$starter/autoexec.cfg" &&
  ! grep -Ei "cg_fov|cg_forceEnemySkin" "$starter/autoexec.cfg" &&
  ! grep -qi com_maxfps "$starter/repconfig.cfg" &&
  [[ -z "$(value imported_config_from)" ]]'
rm "$box/no-runtimes/date"

starter="$box/starter home/baseq3"
ok "Starter Config works on a clean home without perl or python" eval '
  PATH="$box/no-runtimes:$PATH" QLN_HOME="${starter:h}" q apply-defaults &&
  grep -qxF "seta cg_fov \"110\"" "$starter/qzconfig.cfg" &&
  grep -qxF "seta com_maxfps \"250\"" "$starter/qzconfig.cfg" &&
  grep -qxF "seta in_mouse \"2\"" "$starter/qzconfig.cfg" &&
  grep -qxF "seta cg_forceEnemyModel \"keel\"" "$starter/qzconfig.cfg" &&
  grep -qxF "seta cg_forceEnemySkin \"bright\"" "$starter/qzconfig.cfg" &&
  [[ $(grep -Ec "^seta cg_enemy(Head|Upper|Lower)Color \"0x00FF00FF\"$" "$starter/qzconfig.cfg") == 3 ]] &&
  grep -qxF "seta cg_hitBeep \"2\"" "$starter/qzconfig.cfg"'

is "prefs defaults in status" "$(q status | sed -n 's/^pref_//p' | tr '\n' '|')" "metal_hud=0|fps=config|skip_launcher=0|debug_logging=0|"
ok "prefs set updates prefs.conf (zero perl/python)" eval 'PATH="$box/no-runtimes:$PATH" q prefs set metal_hud=1 fps=125 skip_launcher=1 debug_logging=1'
is "prefs.conf persists values" "$(PATH="$box/no-runtimes:$PATH" q prefs get | tr '\n' '|')" "metal_hud=1|fps=125|skip_launcher=1|debug_logging=1|"
is "status reflects updated prefs" "$(q status | sed -n 's/^pref_//p' | tr '\n' '|')" "metal_hud=1|fps=125|skip_launcher=1|debug_logging=1|"
ok "prefs set rejects bad value without modifying prefs.conf" eval '! q prefs set fps=60 && [[ "$(q prefs get fps)" == "125" ]]'
ok "prefs set rejects bad debug_logging without modifying prefs.conf" eval '! q prefs set debug_logging=yes && [[ "$(q prefs get debug_logging)" == "1" ]]'
fi

ok "source, status, check folder, use depot, use steam, use folder, use none run with no perl/python" eval '
  PATH="$box/no-runtimes:$PATH" q source >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q status >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q check folder "$manual_dir" >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q use depot >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q use steam >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q use folder "$manual_dir" >/dev/null &&
  PATH="$box/no-runtimes:$PATH" q use none >/dev/null'
ok "nothing invoked perl or python" test ! -e "$box/runtime.calls"

if (( portable )); then
mig_home="$box/migrate home"
mkdir -p "$mig_home/baseq3"
cat >"$mig_home/baseq3/qzconfig.cfg" <<'CFG'
seta name "TestPlayer"
seta sensitivity "2.5"
seta r_gamma "1.5"
seta cl_renderer "opengl1"
seta r_lastValidRenderer "glmt (OpenGL on Metal)"
seta r_glDriver "opengl32"
seta com_glmtConfigVersion "1"
seta r_vbo "0"
bind w "+forward"
CFG
cat >"$mig_home/baseq3/repconfig.cfg" <<'CFG'
seta r_gl_renderer "glmt (OpenGL on Metal)"
seta r_gl_vendor "glmt"
seta r_vbo "0"
seta cg_fov "105"
CFG

run_migrate() {
  env PATH="$box/no-runtimes:$PATH" QLN_HOME="$1" zsh -c '
    set -euo pipefail
    say() { print -r -- "[ql-native] $*"; }
    eval "$(sed -n "/^migrate_glmt_cfg()/,/^}/p" "'"$here"'/ql-native.zsh")"
    migrate_glmt_cfg
  '
}

ok "migrate_glmt_cfg strips legacy glmt/OpenGL keys in place (zero perl/python)" run_migrate "$mig_home"
ok "migrate_glmt_cfg preserved user cvars and binds" eval '
  grep -qF "seta sensitivity \"2.5\"" "$mig_home/baseq3/qzconfig.cfg" &&
  grep -qF "seta r_gamma \"1.5\"" "$mig_home/baseq3/qzconfig.cfg" &&
  grep -qF "bind w \"+forward\"" "$mig_home/baseq3/qzconfig.cfg" &&
  grep -qF "seta cg_fov \"105\"" "$mig_home/baseq3/repconfig.cfg"'
ok "migrate_glmt_cfg stripped glmt/OpenGL renderer keys and stale r_vbo" eval '
  ! grep -qE "^seta (cl_renderer|r_lastValidRenderer|r_glDriver|com_glmtConfigVersion|r_vbo) " "$mig_home/baseq3/qzconfig.cfg" &&
  ! grep -qE "^seta (r_gl_renderer|r_gl_vendor|r_vbo) " "$mig_home/baseq3/repconfig.cfg"'

printf 'seta r_vbo "0"\n' >>"$mig_home/baseq3/qzconfig.cfg"
after_user_vbo=$(cksum <"$mig_home/baseq3/qzconfig.cfg")
ok "second migrate_glmt_cfg leaves explicit user r_vbo 0 untouched" run_migrate "$mig_home"
is "clean renderermtl cfg was not modified by migrate_glmt_cfg" "$(cksum <"$mig_home/baseq3/qzconfig.cfg")" "$after_user_vbo"

unreadable_home="$box/unreadable migrate home"
mkdir -p "$unreadable_home/baseq3"
printf 'seta com_glmtConfigVersion "1"\n' >"$unreadable_home/baseq3/qzconfig.cfg"
chmod 000 "$unreadable_home/baseq3/qzconfig.cfg"
if [[ ! -r "$unreadable_home/baseq3/qzconfig.cfg" ]]; then
  ok "unreadable qzconfig.cfg fails migrate_glmt_cfg without leaving .tmp" eval '
    ! run_migrate "$unreadable_home" && [[ ! -e "$unreadable_home/baseq3/qzconfig.cfg.tmp" ]]'
fi
chmod 644 "$unreadable_home/baseq3/qzconfig.cfg"
ok "cfg migration invoked zero perl or python" test ! -e "$box/runtime.calls"
ok "removed seed-cfg subcommand is rejected" eval '! q seed-cfg'
stale_bin="$box/stale bin"
mkdir -p "$stale_bin"
: >"$stale_bin/libglmt.dylib"
: >"$stale_bin/libglmt.so"
: >"$stale_bin/opengl1arm64.dylib"
: >"$stale_bin/opengl1x86_64.so"
: >"$stale_bin/metalarm64.dylib"
: >"$stale_bin/ioquakelive.arm64"
run_glmt_audit() {
  QLN_BIN="$1" zsh -c '
    set -euo pipefail
    die() { print -u2 -r -- "DIE:$*"; exit 1; }
    eval "$(sed -n "/^purge_stale_glmt_bins()/,/^}/p" "'"$here"'/ql-native.zsh")"
    eval "$(sed -n "/^audit_no_glmt_bins()/,/^}/p" "'"$here"'/ql-native.zsh")"
    '"$2"'
  '
}
ok "audit_no_glmt_bins refuses stale libglmt and opengl1 binaries" eval '! run_glmt_audit "$stale_bin" audit_no_glmt_bins'
ok "purge_stale_glmt_bins removes legacy glmt/opengl1 binaries and keeps metal binaries" eval '
  run_glmt_audit "$stale_bin" "purge_stale_glmt_bins && audit_no_glmt_bins" &&
  [[ ! -e "$stale_bin/libglmt.dylib" && ! -e "$stale_bin/libglmt.so" &&
     ! -e "$stale_bin/opengl1arm64.dylib" && ! -e "$stale_bin/opengl1x86_64.so" &&
     -f "$stale_bin/metalarm64.dylib" && -f "$stale_bin/ioquakelive.arm64" ]]'

sign_box="$box/sign qzbin"
mkdir -p "$sign_box"/{tmp,src/__MACOSX,src/vm}
touch "$sign_box/src/__MACOSX/junk.dylib" "$sign_box/src/vm/.DS_Store"
print original >"$sign_box/src/vm/game.dylib"
( cd "$sign_box/src" && zip -qr ../qzbin.pk3 . )
run_sign_qzbin() (
  set -euo pipefail
  export TMPDIR="$sign_box/tmp" QLN_SIGN_IDENTITY="Test Identity"
  die() { exit 1; }
  strip() { :; }
  codesign() {
    print -r -- "$@" >>"$sign_box/sign.args"
    [[ "$1" == --force && "${FAIL_SIGN:-0}" == 0 ]] || return 1
    print signed >"${@[-1]}"
  }
  zip() {
    print -r -- "$@" >"$sign_box/zip.args"
    command zip "$@"
  }
  eval "$(sed -n '/^sign_qzbin_pk3()/,/^}/p' "$here/ql-native.zsh")"
  sign_qzbin_pk3 "$sign_box/qzbin.pk3"
)
cp "$sign_box/qzbin.pk3" "$sign_box/original"
ok "failed signing leaves original qzbin and cleans staging" eval '
  ! FAIL_SIGN=1 run_sign_qzbin && cmp "$sign_box/original" "$sign_box/qzbin.pk3" &&
  [[ -z "$(ls -A "$sign_box/tmp")" && -z "$(print -l "$sign_box"/.qzbin-*(N))" ]]'
: >"$sign_box/sign.args"
ok "qzbin signing uses hardened runtime, timestamp and zip -X, omitting Finder metadata" eval '
  run_sign_qzbin &&
  grep -q "^--force --timestamp --options runtime --sign Test Identity .*game.dylib$" "$sign_box/sign.args" &&
  grep -q " -X " "$sign_box/zip.args" &&
  [[ "$(unzip -p "$sign_box/qzbin.pk3" vm/game.dylib)" == signed ]] &&
  ! unzip -Z1 "$sign_box/qzbin.pk3" | grep -E "__MACOSX|[.]DS_Store"'
fi

run_put_icon() {
  local stub_path=$1 rel=$2 app_dir=$3 root_dir=${4:-$repo}
  env PATH="$stub_path" UNAME_S=Darwin ROOT="$root_dir" QLN_BUILD="$box/icon-build" LOGS="$box/icon-logs" QLN_APP="$app_dir" QLN_RELEASE="$rel" zsh -c '
    set -euo pipefail
    say() { print -r -- "[ql-native] $*"; }
    die() { print -u2 -r -- "[ql-native] $*"; exit 1; }
    eval "$(sed -n "/^put_icon()/,/^}/p" "'"$here"'/ql-native.zsh")"
    put_icon
  ' 2>&1
}
stub_no_actool="$box/stub-no-actool"
mkdir -p "$stub_no_actool"
printf '#!/bin/sh\nexit 1\n' >"$stub_no_actool/xcrun"
chmod +x "$stub_no_actool/xcrun"
icon_dev_app="$box/icon-dev/QuakeLive.app"
mkdir -p "$icon_dev_app/Contents/Resources"
touch "$icon_dev_app/Contents/Resources/"{Assets.car,AppIcon.icns}
warn_out=$(run_put_icon "$stub_no_actool:$PATH" 0 "$icon_dev_app")
ok "put_icon warns cleanly and succeeds for dev bundle when actool is unavailable" eval 'has "$warn_out" "warning:" && [[ ! -e "$icon_dev_app/Contents/Resources/Assets.car" && ! -e "$icon_dev_app/Contents/Resources/AppIcon.icns" ]]'
ok "put_icon fails hard for release bundle when actool is unavailable" eval '! run_put_icon "$stub_no_actool:$PATH" 1 "$icon_dev_app"'

stub_empty_actool="$box/stub-empty-actool"
mkdir -p "$stub_empty_actool"
cat >"$stub_empty_actool/xcrun" <<'SH'
#!/bin/sh
if [ "$1" = "-f" ] && [ "$2" = "actool" ]; then echo /usr/bin/actool; exit 0; fi
exit 0
SH
chmod +x "$stub_empty_actool/xcrun"
ok "put_icon fails hard for release bundle when actool produces no Assets.car/AppIcon.icns" eval '! run_put_icon "$stub_empty_actool:$PATH" 1 "$icon_dev_app"'

touch "$icon_dev_app/Contents/Resources/"{Assets.car,AppIcon.icns}
ok "put_icon removes both stale dev resources when compilation produces no icon" eval '
  run_put_icon "$stub_empty_actool:$PATH" 0 "$icon_dev_app" &&
  [[ ! -e "$icon_dev_app/Contents/Resources/Assets.car" && ! -e "$icon_dev_app/Contents/Resources/AppIcon.icns" ]]'

stub_ok_actool="$box/stub-ok-actool"
mkdir -p "$stub_ok_actool"
cat >"$stub_ok_actool/xcrun" <<'SH'
#!/bin/sh
if [ "$1" = "-f" ] && [ "$2" = "actool" ]; then echo /usr/bin/actool; exit 0; fi
out=""
while [ $# -gt 0 ]; do
  if [ "$1" = "--compile" ]; then out="$2"; shift 2; continue; fi
  shift
done
printf 'CAR-TEST' >"$out/Assets.car"
printf 'ICNS-TEST' >"$out/AppIcon.icns"
SH
chmod +x "$stub_ok_actool/xcrun"
ok "put_icon stages Assets.car and AppIcon.icns when actool succeeds" eval 'run_put_icon "$stub_ok_actool:$PATH" 1 "$icon_dev_app" && [[ -s "$icon_dev_app/Contents/Resources/Assets.car" && -s "$icon_dev_app/Contents/Resources/AppIcon.icns" ]]'

if [[ "$(uname -s)" == Darwin ]] && xcrun -f actool >/dev/null 2>&1; then
  real_icon_app="$box/real-icon/QuakeLive.app"
  mkdir -p "$real_icon_app/Contents/Resources"
  ok "macOS put_icon compiles release/AppIcon.icon via xcrun actool" eval '
    run_put_icon "$PATH" 1 "$real_icon_app" &&
    [[ -s "$real_icon_app/Contents/Resources/Assets.car" && -s "$real_icon_app/Contents/Resources/AppIcon.icns" ]]'
fi

if (( portable )); then
lic_app="$box/lic-test/Quake Live Native.app"
lic_src="$box/lic-src"
mkdir -p "$lic_app/Contents/Resources/Fonts" "$lic_app/Contents/Frameworks/Sparkle.framework" "$lic_src/code/SDL3"
print -r -- "GPL2" >"$lic_src/COPYING.txt"
print -r -- "ZLIB" >"$lic_src/code/SDL3/LICENSE.txt"
print -r -- "SPARKLE" >"$box/sparkle-lic.txt"
ok "put_licenses stages all release LICENSES including applauncher-LGPL-2.1.txt and launcher-kit-MIT.txt" eval '
  ROOT="$repo" SHARED="$shared" QLN_APP="$lic_app" QLN_APP_RES="$lic_app/Contents/Resources" QLN_SRC="$lic_src" \
  QLN_EXE="ioquakelive.arm64" QLN_REF="metalarm64.dylib" IOQL_URL="https://example.invalid" \
  IOQL_COMMIT="deadbeef" IOQL_SDL3_COMMIT="cafebabe" SPARKLE_LICENSE="$box/sparkle-lic.txt" \
  zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^put_licenses()/,/^}/p" "'"$here"'/ql-native.zsh")"
    put_licenses
    source "'"$repo"'/scripts/release/quakelive-native.zsh"
    for f in "${LICENSES[@]}"; do
      [[ -s "$QLN_APP_RES/Licenses/$f" ]] || { print -u2 -r -- "missing staged license: $f"; exit 1; }
    done
  '\'' &&
  cmp -s "$shared/applauncher/LICENSE" "$lic_app/Contents/Resources/Licenses/applauncher-LGPL-2.1.txt" &&
  cmp -s "$shared/kit/LICENSE" "$lic_app/Contents/Resources/Licenses/launcher-kit-MIT.txt" &&
  grep -qF "Contents/MacOS/launch" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "applauncher-LGPL-2.1.txt" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "Contents/MacOS/FirstStart" "$lic_app/Contents/Resources/Licenses/README.txt" &&
  grep -qF "launcher-kit-MIT.txt" "$lic_app/Contents/Resources/Licenses/README.txt"'

rot_logs="$box/rot-logs"
mkdir -p "$rot_logs"
run_rotate() {
  LOGS="$rot_logs" zsh -c '
    set -euo pipefail
    eval "$(sed -n "/^rotate_log_file()/,/^}/p" "'"$here"'/ql-native.zsh")"
    eval "$(sed -n "/^rotate_logs()/,/^}/p" "'"$here"'/ql-native.zsh")"
    rotate_logs
  '
}
for idx in 1 2 3 4 5; do
  print -r -- "ql-gen-$idx" >"$rot_logs/ql-native.log"
  print -r -- "flip-gen-$idx" >"$rot_logs/flip-trace.log"
  run_rotate
done
ok "rotate_logs shifts ql-native.log and flip-trace.log through .1..4 and drops older" eval '
  [[ ! -s "$rot_logs/ql-native.log" && ! -e "$rot_logs/flip-trace.log" ]] &&
  [[ "$(cat "$rot_logs/ql-native.log.1")" == "ql-gen-5" && "$(cat "$rot_logs/ql-native.log.4")" == "ql-gen-2" && ! -e "$rot_logs/ql-native.log.5" ]] &&
  [[ "$(cat "$rot_logs/flip-trace.log.1")" == "flip-gen-5" && "$(cat "$rot_logs/flip-trace.log.4")" == "flip-gen-2" && ! -e "$rot_logs/flip-trace.log.5" ]]'
print -r -- "ql-gen-6" >"$rot_logs/ql-native.log"
run_rotate
ok "rotate_logs preserves flip-trace.log.1..4 when no new flip-trace.log exists" eval '
  [[ "$(cat "$rot_logs/ql-native.log.1")" == "ql-gen-6" && "$(cat "$rot_logs/flip-trace.log.1")" == "flip-gen-5" ]]'
fi

cl_box="$box/collect sandbox"
cl_logs="$cl_box/logs"
cl_home="$cl_box/home"
cl_work="$cl_box/work"
cl_diag="$cl_box/diag"
cl_dest="$cl_box/desktop out"
cl_app="$cl_box/Quake Live Native.app"
mkdir -p "$cl_logs" "$cl_home/baseq3" "$cl_work/data" "$cl_diag" "$cl_app/Contents/Resources" "$cl_app/Contents/MacOS"
print -r -- "ioquakezero f38a5be1, SDL3 fa2c02bb, renderermtl test123" >"$cl_app/Contents/Resources/VERSION"
cat >"$cl_app/Contents/Info.plist" <<'PLIST'
<dict>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1.0.0</string>
</dict>
PLIST
print -r -- "metal_hud=1" >"$cl_work/prefs.conf"
print -r -- "debug_logging=1" >>"$cl_work/prefs.conf"
print -r -- "source=depot" >"$cl_work/data/source.conf"
print -r -- "source_path=$HOME/Library/Application Support/Steam/depot" >>"$cl_work/data/source.conf"
print -r -- "source_label=Steam (macOS)" >>"$cl_work/data/source.conf"

fake_steam64="7656119""8012345678"
cat >"$cl_logs/ql-native.log" <<EOF
=== 2026-12-10 00:10:00 $HOME/QuakeLive.app/Contents/MacOS/ioquakelive.arm64 +connect 203.0.113.42:27960
user=/Users/aliceplayer/game aliceplayer Alice Quake host=alices-studio.local
steam=$fake_steam64 steam3=[U:1:123456] email=alice@example.org ipv6=[2001:db8::42]:27960 IPv6:2001:db8::99 ip:fe80::7
^1Fragger99^7 entered the game
^1Fragger99^7: meet me at rail, my discord is fragger#1234
(Fragger99): team chat secret callout
say private lobby chat
^3WARNING: shader missing
loopback=127.0.0.1 version=v1.2.3.4
password=SuperSecret1 token: "TokSecret3"
seta rconPassword "RconSecret2"
Serial Number: C02XYZ123456
renderermtl: init complete device="Apple M5 Max" mode=layer size=3840x2160 metallib=renderermtl.metallib metallib_load_ms=0.41ms metallib_cached=0 depth_storage=memoryless alloc_bytes=104857600 presenter_threads=1 inplace_gamma=1
renderermtl: stats frames=1000 fps=250.0 gpu_avg=0.75ms gpu_p99=1.10ms gpu_worst=1.30ms flip_p50=0.85ms flip_p99=1.20ms shown=1000 dropped=1 late=2 phase=0.10ms/95% [0 0 0 0 0 0 0 0 0 0] alloc=128.50MB (134742016) draws=9000 vbo_draws=7000 vbo_ibo_draws=1000 vbo_idx=400000 vbo_bytes=1687040 frame_p50=4.00ms frame_p99=4.25ms submit_avg=0.20ms submit_p99=0.35ms present_gpu_avg=0.09ms present_gpu_worst=0.22ms
renderermtl: stats frames=1000 fps=248.0 gpu_avg=0.95ms gpu_p99=1.40ms gpu_worst=1.65ms flip_p50=0.95ms flip_p99=1.55ms shown=998 dropped=2 late=3 phase=0.15ms/94% [0 0 0 0 0 0 0 0 0 0] alloc=142.25MB (149159936) draws=9500 vbo_draws=7200 vbo_ibo_draws=1100 vbo_idx=410000 vbo_bytes=1687040 frame_p50=4.02ms frame_p99=4.60ms submit_avg=0.24ms submit_p99=0.42ms present_gpu_avg=0.11ms present_gpu_worst=0.28ms
renderermtl: shutdown complete alloc_bytes=4194304 presenter_threads=0 frames=2000 draws=18500 alpha_uploads=1 video_uploads=0 pso_total=45 pso_after_frame1=0 geom_max=524288 vbo_allocs=1 vbo_bytes=1687040 vbo_draws=14200 vbo_ibo_draws=2100 vbo_idx=810000 sky_draws=100 fog_draws=0 dlight_draws=0 ql_bloom=0 ql_bloom_fused=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=120 present_pass=10 present_bypass=50 present_inplace=40
EOF
print -r -- "older session 1 from $HOME/prev" >"$cl_logs/ql-native.log.1"
print -r -- "older session 2 from alice@example.org" >"$cl_logs/ql-native.log.2"
print -r -- "flip header\n0 1.0 2.0" >"$cl_logs/flip-trace.log"
print -r -- "flip prev 1" >"$cl_logs/flip-trace.log.1"
cat >"$cl_home/baseq3/qconsole.log" <<EOF
console line $HOME/cfg ip=198.51.100.7
^1Fragger99^7: console chat secret
say_team drop quad
^1Fragger99^7 connected
EOF

cat >"$cl_home/baseq3/qzconfig.cfg" <<'CFG'
bind w "+forward"
bind t "say private team callout"
seta name "^1Fragger99^7"
seta password "CfgPassword1"
seta rconPassword "CfgRcon1"
seta cl_connect "198.51.100.9:27960"
seta r_mode "-2"
seta r_fullscreen "2"
seta r_gamma "1.3"
seta r_ext_multisample "4"
seta r_badpath "/Users/aliceplayer/secret"
seta r_badip "203.0.113.99"
seta com_maxfps "250"
seta com_busyWait "0"
seta com_preciseFrameTiming "1"
seta snaps "40"
seta cl_maxpackets "125"
seta cl_timenudge "0"
seta sv_fps "40"
seta in_mouse "1"
seta m_filter "0"
seta cg_bob "0"
seta cg_fov "110"
seta cg_predictItems "1"
CFG
cat >"$cl_home/baseq3/repconfig.cfg" <<'CFG'
seta r_enableBloom "0"
seta cg_zoomfov "55"
CFG

cat >"$cl_diag/ioquakelive.arm64-2026-12-10-001000.ips" <<'IPS'
{"procPath":"\/Users\/aliceplayer\/Applications\/Quake Live Native.app\/Contents\/MacOS\/ioquakelive.arm64","bug_type":"309"}
IPS
cat >"$cl_diag/FirstStart_2026-12-10_alices-studio.spin" <<'SPIN'
Path: /Applications/Quake Live Native.app/Contents/MacOS/FirstStart
Host: alices-studio.local
SPIN
cat >"$cl_diag/FirstStart-other-app.ips" <<'IPS'
{"procPath":"/Applications/Quake II on Mac.app/Contents/MacOS/FirstStart"}
IPS
print -r -- '{"procPath":"/Applications/Safari.app/Contents/MacOS/Safari"}' >"$cl_diag/Safari-2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Quake Live Native.app/Contents/MacOS/ioquakelive.arm64"}' >"$cl_diag/ioquakelive.arm64-old.ips"
touch -t 202001010000 "$cl_diag/ioquakelive.arm64-old.ips"
print -r -- 'bearer eyJ1234567890' >"$cl_diag/ioquakelive.arm64-leaked.ips"

cl_unified="$cl_box/fake-log"
cat >"$cl_unified" <<'LOGSTUB'
#!/bin/sh
cat <<'OUT'
2026-12-10 00:05:01.100 E  ioquakelive.arm64[1234:56] (IOGPU) IOGPUMetalError: command buffer fault
2026-12-10 00:05:02.200 E  SecretOtherApp[9999:10] (IOGPU) IOGPUMetalError: other app fault
2026-12-10 00:05:03.300 E  kernel[0:1] (AGXAccelerator) GPU fault in ioquakelive
OUT
LOGSTUB
chmod +x "$cl_unified"

cl_zip=$(PATH="$box/no-runtimes:$PATH" QLN_WORK="$cl_work" QLN_HOME="$cl_home" QOM_LOGS="$cl_logs" \
  QLN_APP="$cl_app" QLN_DIAG_DIR="$cl_diag" QLN_COLLECT_SKIP_SYS=1 \
  QLN_COLLECT_USER="aliceplayer" QLN_COLLECT_FULLNAME="Alice Quake" QLN_COLLECT_HOSTNAME="alices-studio" \
  QLN_SCREEN_LIMIT="120 8.3 16.7" QLN_COLLECT_UNIFIED_LOG="$cl_unified" \
  "$here/ql-native.zsh" collect-logs "$cl_dest")
ok "collect-logs writes zip to dest_dir and prints path on stdout (zero perl/python)" eval '
  [[ -f "$cl_zip" && "${cl_zip:h}" == "$cl_dest" && "${cl_zip:t}" == Quake-Live-Native-logs-*.zip ]]'
ok "collect-logs invoked zero perl or python" test ! -e "$box/runtime.calls"

cl_unz="$cl_box/unzipped"
mkdir -p "$cl_unz"
unzip -q "$cl_zip" -d "$cl_unz"
cl_root=("$cl_unz"/Quake-Live-Native-logs-*(N/[1]))
cl_dir="$cl_root[1]"
ok "collect-logs zip contains expected logs, metadata, reports, and left-out.txt" eval '
  [[ -f "$cl_dir/logs/ql-native.log" && -f "$cl_dir/logs/ql-native.log.1" && -f "$cl_dir/logs/ql-native.log.2" &&
     -f "$cl_dir/logs/flip-trace.log" && -f "$cl_dir/logs/flip-trace.log.1" && -f "$cl_dir/logs/qconsole.log" &&
     -f "$cl_dir/prefs.conf" && -f "$cl_dir/source.conf" && -f "$cl_dir/VERSION" &&
     -f "$cl_dir/session-report.txt" && -f "$cl_dir/game-graphics-settings.txt" &&
     -f "$cl_dir/system-info.txt" && -f "$cl_dir/gpu-errors.txt" && -f "$cl_dir/left-out.txt" ]]'

ok "session-report.txt summarizes init, stats windows, GPU/flip/frame ms, dropped/late, VRAM peak, present paths, and pso_after_frame1" eval '
  grep -qF "Init (1): device=\"Apple M5 Max\"" "$cl_dir/session-report.txt" &&
  grep -qF "Stats windows: 2 (frames=2000, shown=1998, dropped=3, late=5)" "$cl_dir/session-report.txt" &&
  grep -qF "GPU ms: avg=0.85 (max_window=0.95) p99_max=1.40 worst=1.65" "$cl_dir/session-report.txt" &&
  grep -qF "Flip ms: p50_avg=0.90 (p50_max=0.95) p99_max=1.55" "$cl_dir/session-report.txt" &&
  grep -qF "Frame ms: p50_avg=4.01 (p50_max=4.02) p99_max=4.60" "$cl_dir/session-report.txt" &&
  grep -qF "VRAM peak: 142.25 MB (149159936 bytes)" "$cl_dir/session-report.txt" &&
  grep -qF "pso_after_frame1=0" "$cl_dir/session-report.txt" &&
  grep -qF "present_pass=10 present_bypass=50 present_inplace=40" "$cl_dir/session-report.txt"'

ok "game-graphics-settings.txt keeps allowlisted cvars and omits binds, chat, IPs, paths, and secrets" eval '
  grep -qF "r_mode = -2" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_maxfps = 250" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_busyWait = 0" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_preciseFrameTiming = 1" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "snaps = 40" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "cl_maxpackets = 125" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "in_mouse = 1" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "cg_fov = 110" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_enableBloom = 0" "$cl_dir/game-graphics-settings.txt" &&
  ! grep -qiE "bind|callout|CfgPassword|CfgRcon|198\.51\.100|203\.0\.113|aliceplayer|cg_zoomfov|r_badpath|r_badip" "$cl_dir/game-graphics-settings.txt"'

ok "system-info.txt reports QLN_SCREEN_LIMIT, app version, bundle state, crashes, and GPU error summary" eval '
  grep -qF "App Info.plist: version 1.0.0 (1.0.0)" "$cl_dir/system-info.txt" &&
  grep -qF "Display limit now (macOS, the main screen): 120 fps, refresh interval 8.3-16.7 ms" "$cl_dir/system-info.txt" &&
  grep -qF "IOGPUMetalError: 1 in Quake Live Native, 1 in other apps" "$cl_dir/system-info.txt"'

ok "gpu-errors.txt counts other apps without naming them" eval '
  grep -qF "IOGPUMetalError: 1 in Quake Live Native, 1 in other apps" "$cl_dir/gpu-errors.txt" &&
  ! grep -qF "SecretOtherApp" "$cl_dir/gpu-errors.txt"'

ok "crash-reports collects only recent QL Native reports, redacts host in filename, and excludes leaked/foreign/old reports" eval '
  [[ -f "$cl_dir/crash-reports/ioquakelive.arm64-2026-12-10-001000.ips" &&
     -f "$cl_dir/crash-reports/FirstStart_2026-12-10_HOST.spin" &&
     ! -e "$cl_dir/crash-reports/FirstStart-other-app.ips" &&
     ! -e "$cl_dir/crash-reports/Safari-2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/ioquakelive.arm64-old.ips" &&
     ! -e "$cl_dir/crash-reports/ioquakelive.arm64-leaked.ips" ]] &&
  grep -qF "crash-reports/ioquakelive.arm64-leaked.ips" "$cl_dir/left-out.txt"'

ok "redaction replaced private values with markers while preserving loopback, warnings, and version strings" eval '
  grep -qF "~/QuakeLive.app" "$cl_dir/logs/ql-native.log" &&
  grep -qF "/Users/USER/game" "$cl_dir/logs/ql-native.log" &&
  grep -qF "NAME" "$cl_dir/logs/ql-native.log" &&
  grep -qF "HOST" "$cl_dir/logs/ql-native.log" &&
  grep -qF "PLAYER entered the game" "$cl_dir/logs/ql-native.log" &&
  grep -qF "PLAYER connected" "$cl_dir/logs/qconsole.log" &&
  grep -qF "^3WARNING: shader missing" "$cl_dir/logs/ql-native.log" &&
  grep -qF "steam=STEAMID" "$cl_dir/logs/ql-native.log" &&
  grep -qF "email=EMAIL" "$cl_dir/logs/ql-native.log" &&
  grep -qF "ipv6=[IP]:27960 IPv6:IP ip:IP" "$cl_dir/logs/ql-native.log" &&
  grep -qF "loopback=127.0.0.1 version=v1.2.3.4" "$cl_dir/logs/ql-native.log" &&
  grep -qF "password=REDACTED" "$cl_dir/logs/ql-native.log" &&
  grep -qF "rconPassword \"REDACTED\"" "$cl_dir/logs/ql-native.log" &&
  grep -qF "token: \"REDACTED\"" "$cl_dir/logs/ql-native.log"'

ok "zero private values, chat lines, or player names leak anywhere in collected zip" eval '
  ! grep -riF -e "$HOME" -e "aliceplayer" -e "Alice Quake" -e "alices-studio" -e "$fake_steam64" \
    -e "Fragger99" -e "fragger#1234" -e "team chat secret" -e "private lobby chat" -e "console chat secret" -e "drop quad" \
    -e "203.0.113.42" -e "198.51.100.7" -e "2001:db8::42" -e "2001:db8::99" -e "fe80::7" -e "alice@example.org" \
    -e "SuperSecret1" -e "RconSecret2" -e "TokSecret3" -e "C02XYZ123456" -e "eyJ1234567890" "$cl_dir"'

cl_skip_zip=$(QLN_WORK="$cl_work" QLN_HOME="$cl_home" QOM_LOGS="$cl_logs" \
  QLN_APP="$cl_app" QLN_DIAG_DIR="$cl_box/no-diag" QLN_COLLECT_SKIP_SYS=1 \
  "$here/ql-native.zsh" collect-logs "$cl_box/skip-out")
cl_skip_unz="$cl_box/skip-unz"
mkdir -p "$cl_skip_unz"
unzip -q "$cl_skip_zip" -d "$cl_skip_unz"
cl_skip_dir=("$cl_skip_unz"/Quake-Live-Native-logs-*(N/[1]))
ok "collect-logs skips unified log cleanly when QLN_COLLECT_SKIP_SYS=1" grep -qF "skipped" "$cl_skip_dir[1]/gpu-errors.txt"

print -r -- "not-a-dir" >"$cl_box/blocked-dest"
cl_fb_zip=$(QLN_WORK="$cl_work" QLN_HOME="$cl_home" QOM_LOGS="$cl_logs" \
  QLN_APP="$cl_app" QLN_DIAG_DIR="$cl_box/no-diag" QLN_COLLECT_SKIP_SYS=1 \
  "$here/ql-native.zsh" collect-logs "$cl_box/blocked-dest")
ok "collect-logs falls back to QOM_LOGS when destination is not writable" eval '
  [[ -f "$cl_fb_zip" && "${cl_fb_zip:h}" == "$cl_logs" ]]'

cl_big_logs="$cl_box/big-logs"
mkdir -p "$cl_big_logs"
{
  print -r -- "=== BIG_HEADER_SENTINEL"
  yes "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" | head -n 90000 || true
  print -r -- "=== BIG_TAIL_SENTINEL"
} >"$cl_big_logs/ql-native.log"
cl_big_zip=$(QLN_WORK="$cl_work" QLN_HOME="$cl_home" QOM_LOGS="$cl_big_logs" \
  QLN_APP="$cl_app" QLN_DIAG_DIR="$cl_box/no-diag" QLN_COLLECT_SKIP_SYS=1 \
  "$here/ql-native.zsh" collect-logs "$cl_box/big-out")
cl_big_unz="$cl_box/big-unz"
mkdir -p "$cl_big_unz"
unzip -q "$cl_big_zip" -d "$cl_big_unz"
cl_big_dir=("$cl_big_unz"/Quake-Live-Native-logs-*(N/[1]))
ok "collect-logs trims >5MB ql-native.log while preserving header and tail" eval '
  grep -qF "BIG_HEADER_SENTINEL" "$cl_big_dir[1]/logs/ql-native.log" &&
  grep -qF "trimmed to header + last 5 MB" "$cl_big_dir[1]/logs/ql-native.log" &&
  grep -qF "BIG_TAIL_SENTINEL" "$cl_big_dir[1]/logs/ql-native.log" &&
  (( $(wc -c <"$cl_big_dir[1]/logs/ql-native.log") < 5100000 ))'

lk_dir="$cl_box/leak-unit"
mkdir -p "$lk_dir"
: >"$lk_dir/empty"
print -r -- "Fragger99" >"$lk_dir/plong"
ok "collect_leak_check fails closed on unredacted IPv6, Steam3, space-form secrets, player names, and chat" eval '
  zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^collect_leak_check()/,/^}/p" "'"$here"'/ql-native.zsh")"
    d="'"$lk_dir"'"
    for s in "IPv6:2001:db8::42" "[U:1:987654]" "seta password SecretPass" "aa:bb:cc:dd:ee:ff" "Fragger99 entered"; do
      print -r -- "$s" >"$d/case.txt"
      if collect_leak_check "$d/case.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" 0; then exit 1; fi
    done
    print -r -- "^1Other^7: leaked chat" >"$d/chat.txt"
    if collect_leak_check "$d/chat.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/empty" "$d/empty" 1; then exit 1; fi
    print -r -- "IPv6:IP [U:1:STEAMID] seta password REDACTED MAC-ADDRESS PLAYER entered" >"$d/clean.txt"
    collect_leak_check "$d/clean.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" 1
  '\'''

if (( portable )); then
fixture="$box/plan"
mkdir -p "$fixture"/{scripts,app,docs,renderermtl,release}
cp "$here/ql-native.zsh" "$fixture/scripts/" && cp "$shared/scripts/common.zsh" "$fixture/scripts/"
git init -q "$fixture"
fixture_commit() {
  print x >>"$fixture/$1"
  git -C "$fixture" add .
  git -C "$fixture" -c user.email=test@example.invalid -c user.name=test commit -qm fixture
}
plan() { "$fixture/scripts/ql-native.zsh" verify --base HEAD~ --scope auto --dry-run; }
fixture_commit README.md
fixture_commit docs/change.md
is "auto docs skips builds" "$(plan)" "[ql-native] verify scopes: docs"
fixture_commit release/README.md
is "auto release Markdown checks the public export" "$(plan)" "[ql-native] verify scopes: bundle release"
fixture_commit app/window.swift
is "auto UI skips renderer and shaders" "$(plan)" "[ql-native] verify scopes: bundle firststart"
fixture_commit renderermtl/shaders.mk
is "auto shaders skips Swift" "$(plan)" "[ql-native] verify scopes: renderer shaders"
is "explicit comma and space scopes deduplicate" "$(q verify --scope source,bundle release source --dry-run)" "[ql-native] verify scopes: source bundle release"

cache="$box/cache"
cache_test() {
  QLN_CACHE_DIR="$cache" zsh -c 'source "$1" status >/dev/null; eval "$2"' test "$here/ql-native.zsh" "$1"
}
pin=$(git -C "$fixture" rev-parse HEAD)
export fixture pin
ok "pinned clone reuses local mirror with the upstream gone" cache_test '
  checkout_pin "$QLN_CACHE_DIR/a" "$fixture" "$pin"
  mv "$fixture" "$fixture.offline"
  checkout_pin "$QLN_CACHE_DIR/b" "$fixture" "$pin"
  [[ -s "$QLN_CACHE_DIR/b/.git/objects/info/alternates" && "$(git -C "$QLN_CACHE_DIR/b" rev-parse HEAD)" == "$pin" ]]'
mkdir -p "$cache/keep"
print safe >"$cache/keep/file"
ok "refuses nonempty sources without Git metadata" eval '! QLN_SRC="$cache/keep" q fetch && grep -qx safe "$cache/keep/file"'
cache_test 'cache_publish "$QLN_CACHE_DIR/bad" false' >/dev/null 2>&1
is "failed publication rejects the entry" "$?" 1
cache_test 'interrupt() { kill -TERM $sysparams[pid]; }; cache_publish "$QLN_CACHE_DIR/signal" interrupt' >/dev/null 2>&1
is "signal exits the publisher" "$?" 143
ok "failed and interrupted publications release staging and locks" eval '[[ -z "$(print -r -- "$cache"/{bad,signal}*(N))" ]]'

mac_stage() {
  QLN_BUILD_LOCK="$box/mac.lock" QLN_CACHE_DIR="$cache" QLN_FIRSTSTART="$fs" QLN_APP="$box/Fast.app" \
    zsh -c '
      uname() { [[ "$1" == -s ]] && print Darwin || print arm64; }
      cc() { [[ "$1" == --version ]] && { print stub; return; }; print launch >"${argv[-2]}"; }
      codesign() {
        if [[ "$1" == --force && "${argv[-1]}" == *.app ]]; then
          mkdir -p "$QLN_APP/Contents/_CodeSignature"
          print signed >"$QLN_APP/Contents/_CodeSignature/CodeResources"
        fi
      }
      xcrun() {
        [[ "$1" == actool ]] || return 0
        print icon >"$4/Assets.car"
        print icon >"$4/AppIcon.icns"
      }
      lipo() { print arm64; }
      otool() { [[ "$1" == -l ]] || return 0; print -rl -- "minos 15.0" "cmd LC_RPATH" "cmdsize 32" "path @loader_path"; }
      plutil() { [[ "$1" != -extract ]] || print 15.0; }
      for tool in strip install_name_tool nm; do functions[$tool]="return 0"; done
      if [[ "$2" == setup ]]; then
        source "$1" status >/dev/null
        sdl_path
        mkdir -p "$QLN_SDL/lib"
        print sdl >"$QLN_SDL/lib/libSDL3.dylib"
      else
        source "$1" bundle --fast
      fi' test "$here/ql-native.zsh" "${1:-}" 2>&1
}
fast_out="$qln/build/ioquakezero/release-darwin-arm64"
mkdir -p "$fast_out"/{renderermtl,baseq3}
for f in ioquakelive.arm64 metalarm64.dylib renderermtl.metallib baseq3/{qzbin,pak01}.pk3 renderermtl/test.d; do
  print MTLB >"$fast_out/$f"
done
chmod +x "$fast_out/ioquakelive.arm64"
mac_stage setup
ok "bundle --fast builds missing shared bundle" mac_stage
fast_app="$box/Fast.app/Contents"
print updated >"$fast_out/metalarm64.dylib"
fast_log=$(mac_stage)
ok "fast hit swaps changed renderer" eval 'has "$fast_log" "fast shared restage" && grep -qx updated "$fast_app/MacOS/metalarm64.dylib"'
print changed >>"$fs/FirstStart"
ok "FirstStart input change rebuilds bundle" eval 'mac_stage && cmp -s "$fs/FirstStart" "$fast_app/MacOS/FirstStart"'
print checkout >"$fast_app/Resources/launcher.conf"
ok "changed launcher mode forces shared rewrite" eval 'mac_stage && grep -qx "window FirstStart" "$fast_app/Resources/launcher.conf"'
fi

rel_app="$box/release-check/Quake Live Native.app"
ok "release app bundle passes quakelive-native.zsh metadata, release_commit, release_macho, and release_check" zsh -c '
  set -euo pipefail
  repo=$1 fs=$2 app=$3
  cd "$repo"
  source scripts/release/quakelive-native.zsh
  env -u QLN_BUNDLE_ID -u QLN_BUNDLE_NAME QLN_BUNDLE=app QLN_FIRSTSTART="$fs" \
    QLN_APP="$app" QLN_APP_VERSION="$APP_VERSION" QLN_BUNDLE_ID="$BUNDLE_ID" QLN_BUNDLE_NAME="$APP_NAME" \
    QLN_FEED_URL="$FEED_URL" QLN_ED_PUBLIC_KEY="AAAAC3NzaC1lZDI1NTE5AAAAIA==" \
    scripts/ql-native.zsh bundle-conf >/dev/null
  plist="$app/Contents/Info.plist"
  grep -qF "<key>CFBundleShortVersionString</key><string>$APP_VERSION</string>" "$plist"
  grep -qF "<key>CFBundleVersion</key><string>$APP_VERSION</string>" "$plist"
  grep -qF "<key>CFBundleIdentifier</key><string>cz.jandrly.quakeliveonmac</string>" "$plist"
  grep -qF "<key>SUFeedURL</key><string>https://quakelive.onmac.io/appcast.xml</string>" "$plist"
  mkdir -p "$app/Contents/Resources/baseq3"
  for f in MacOS/ioquakelive.arm64 MacOS/metalarm64.dylib MacOS/libSDL3.0.dylib \
           Resources/renderermtl.metallib Resources/Assets.car Resources/AppIcon.icns \
           Resources/baseq3/qzbin.pk3 Resources/baseq3/pak01.pk3; do
    print -r -- stub >"$app/Contents/$f"
  done
  printf "ioquakezero test\ncommit abc12345\n" >"$app/Contents/Resources/VERSION"
  [[ "$(release_commit "$app")" == "abc12345" ]]
  machos=("${(@f)$(release_macho "$app")}")
  [[ "${machos[*]}" == "Contents/MacOS/libSDL3.0.dylib Contents/MacOS/metalarm64.dylib Contents/MacOS/ioquakelive.arm64 Contents/MacOS/FirstStart" ]]
  sed -i.bak "s/^run ioquakelive[.][^ ]*/run ioquakelive.arm64/" "$app/Contents/Resources/launcher.conf"
  rm -f "$app/Contents/Resources/launcher.conf.bak"
  wrong=$(release_check "$app")
  [[ -z "$wrong" ]] || { print -u2 -r -- "unexpected release_check errors: $wrong"; exit 1; }
  print -r -- bad >"$app/Contents/MacOS/libvulkan.dylib"
  [[ "$(release_check "$app")" == *"forbidden glmt/opengl/vulkan binaries"* ]]
  rm -f "$app/Contents/MacOS/libvulkan.dylib"
  print -r -- extra >"$app/Contents/Resources/Art/extra.png"
  [[ "$(release_check "$app")" == *"unexpected files"* ]]
  rm -f "$app/Contents/Resources/Art/extra.png"
  print -r -- "env QLM_DEBUG=1" >>"$app/Contents/Resources/launcher.conf"
  [[ "$(release_check "$app")" == *"QLM_DEBUG"* ]]
' _ "$repo" "$fs" "$rel_app"

[[ "$(uname -s)" != Darwin ]] || defaults delete "$QLN_BUNDLE_ID" >/dev/null 2>&1 || true
print -r -- "$checks checks, $failures failures"
[[ -n "${1:-}" ]] || rm -rf "$box"
(( failures == 0 ))
