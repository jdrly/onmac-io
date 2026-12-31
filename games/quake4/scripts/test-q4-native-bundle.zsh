#!/bin/zsh
set -uo pipefail
here="${0:A:h}"
repo="${here:h}"
src_work="${Q4M_WORK:-$repo/work/q4m}"
unset Q4M_BUNDLE Q4M_APP Q4M_DATA Q4M_HOME Q4M_STORE Q4M_WORK Q4M_FEED_URL Q4M_ED_PUBLIC_KEY Q4M_APP_VERSION Q4M_EXTRA_BOTTLES Q4M_STEAM_DEPOT Q4M_IMPORT_CONFIG Q4M_SPARKLE Q4M_SIGN_IDENTITY Q4M_ENTITLEMENTS Q4M_FIRSTSTART QL_LOGS QL_DOWNLOADS QOM_LOGS QOM_ROOT QOM_SHARED

platform_only=0
if [[ "${1:-}" == --platform ]]; then
  platform_only=1
  shift
fi

box="${1:-${TMPDIR:-/tmp}/q4-native-bundle-test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"
trap "rm -rf -- ${(q)box}" EXIT INT TERM

export Q4M_CACHE_DIR="${Q4M_CACHE_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/q4-metal}"
export HOME="$box/user home"
mkdir -p "$HOME"
export QL_WORK="$box/work dir"
export Q4M_SRC="${Q4M_SRC:-$src_work/src}"

case "$(uname -m)" in
  arm64|aarch64) arch=arm64 ;;
  x86_64|amd64)  arch=x64 ;;
  *)             arch="$(uname -m)" ;;
esac
EXE="openQ4-client_$arch"

mkdir -p "$box/no-script-deps"
for t in python3 perl shasum; do
  printf '#!/bin/sh\necho "$0 $*" >>"%s"\nexit 97\n' "$box/forbidden-tools.calls" >"$box/no-script-deps/$t"
  chmod +x "$box/no-script-deps/$t"
done

mkdir -p "$box/launch-cache"
cat >"$box/launch-cache/cc" <<SH
#!/bin/sh
out= prev= key=
for arg in "\$@"; do
  if [ "\$prev" = -o ]; then out=\$arg; else key="\$key \$arg"; fi
  prev=\$arg
done
cached="$box/launch-cache/\$(printf %s "\$key" | cksum | tr ' ' -)"
[ -x "\$cached" ] || "$(command -v cc)" "\$@" && { [ -x "\$cached" ] || cp "\$out" "\$cached"; } && cp "\$cached" "\$out"
SH
chmod +x "$box/launch-cache/cc"
export PATH="$box/launch-cache:$PATH"
RUNTIME_PATH="$box/no-script-deps:$PATH"

q() { PATH="$RUNTIME_PATH" "$here/q4-metal.zsh" "$@" 2>&1; }
snap() { state="$(q source)"; }
value() { print -r -- "$state" | sed -n "s/^$1=//p"; }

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

verify_scopes() (
  mkdir "$box/scopes" && cd "$box/scopes"
  git init -q
  git -c user.name=test -c user.email=test@example.invalid commit -qm base --allow-empty
  mkdir -p app patches/openq4 q4mtl tools/q4proto
  touch app/view.swift patches/openq4/0016-retained-ui.patch q4mtl/a.mm tools/q4proto/net.py
  git add app patches q4mtl tools
  git -c user.name=test -c user.email=test@example.invalid commit -qm mixed
  GIT_DIR="$PWD/.git" "$here/q4-metal.zsh" verify --scope auto --base HEAD~1 --dry-run
)
make_zip() {
  local f=$1
  mkdir -p "${f:h}"
  python3 - "$f" <<'PY'
import sys, zipfile
with zipfile.ZipFile(sys.argv[1], "w", compression=zipfile.ZIP_STORED) as zf:
    zf.writestr("stub.txt", "ok")
PY
}

make_core_paks() {
  local dir=$1 upper=${2:-0} i name
  mkdir -p "$dir"
  for i in {1..22}; do
    name=$(printf 'pak%03d.pk4' "$i")
    (( upper )) && name="${(U)name}"
    make_zip "$dir/$name"
  done
}

test_prefs() {
is "auto verification combines touched scopes" "$(verify_scopes)" "[q4-metal] verify scopes: bundle ui renderer net"

is "default pref fps is 240" "$(q prefs get fps)" "240"
is "default pref metal_hud is 0" "$(q prefs get metal_hud)" "0"
is "default pref skip_launcher is 0" "$(q prefs get skip_launcher)" "0"
is "default pref debug_logging is 0" "$(q prefs get debug_logging)" "0"
ok "prefs set metal_hud=1 fps=uncapped skip_launcher=1 debug_logging=1" q prefs set metal_hud=1 fps=uncapped skip_launcher=1 debug_logging=1
snap
is "saved pref fps=uncapped" "$(value pref_fps)" "uncapped"
is "saved pref metal_hud=1" "$(value pref_metal_hud)" "1"
is "saved pref skip_launcher=1" "$(value pref_skip_launcher)" "1"
is "saved pref debug_logging=1" "$(value pref_debug_logging)" "1"
ok "source no longer emits pref_preset" eval '! q source | grep -q "^pref_preset="'
ok "prefs set fps=125" q prefs set fps=125
is "saved pref fps=125" "$(q prefs get fps)" "125"
ok "prefs set fps=config" q prefs set fps=config
is "saved pref fps=config" "$(q prefs get fps)" "config"
ok "prefs rejects invalid fps=60" eval '! q prefs set fps=60'
ok "prefs rejects removed preset key on get and set" eval '! q prefs get preset && ! q prefs set preset=competitive && ! q prefs set preset=standard'
ok "prefs rejects invalid debug_logging=yes without modifying prefs.conf" eval '! q prefs set debug_logging=yes && [[ "$(q prefs get debug_logging)" == "1" ]]'
ok "prefs rejects invalid key" eval '! q prefs set bogus=1'

preset_home="$QL_WORK/q4m/home"
mkdir -p "$preset_home/baseoq4"
cat >"$preset_home/baseoq4/openQ4Config.cfg" <<'CFG'
bind "w" "+forward"
seta sensitivity "2.75"
seta m_yaw "0.022"
seta m_pitch "0.022"
seta g_fov "105"
seta cl_player_brightskin_enemy "1"
seta g_simpleItems "1"
seta r_forceAmbient "1"
seta si_fps "90"
seta g_matchProfile "competitive_duel"
seta g_forceModel "model_player_tactical_transfer_bright"
CFG
cat >"$preset_home/baseoq4/q4m_competitive.cfg" <<'CFG'
set r_forceAmbient "1"
set si_fps "90"
set g_matchProfile "competitive_duel"
CFG
cat >"$preset_home/baseoq4/autoexec.cfg" <<'CFG'
echo "user autoexec before"
// BEGIN q4-metal managed competitive preset
exec q4m_competitive.cfg
// END q4-metal managed competitive preset
echo "user autoexec after"
CFG
print -r -- 'seta hud_showSpeed "1"' >"$QL_WORK/q4m/preset-backup.cfg"
print -r -- 'preset=competitive' >>"$QL_WORK/q4m/prefs.conf"
ok "legacy competitive preset is automatically cleaned up on source (deletes cfg, strips hook, restores backup, clears pref)" eval '
  q source >/dev/null &&
  [[ ! -e "$preset_home/baseoq4/q4m_competitive.cfg" ]] &&
  [[ ! -e "$QL_WORK/q4m/preset-backup.cfg" ]] &&
  ! grep -qF "q4m_competitive.cfg" "$preset_home/baseoq4/autoexec.cfg" &&
  ! grep -qF "BEGIN q4-metal managed competitive preset" "$preset_home/baseoq4/autoexec.cfg" &&
  grep -qxF '\''echo "user autoexec before"'\'' "$preset_home/baseoq4/autoexec.cfg" &&
  grep -qxF '\''echo "user autoexec after"'\'' "$preset_home/baseoq4/autoexec.cfg" &&
  grep -qxF '\''bind "w" "+forward"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  grep -qxF '\''seta sensitivity "2.75"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  grep -qxF '\''seta m_yaw "0.022"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  grep -qxF '\''seta m_pitch "0.022"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  grep -qxF '\''seta g_fov "105"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_showSpeed "1"'\'' "$preset_home/baseoq4/openQ4Config.cfg" &&
  ! grep -qE "cl_player_brightskin_enemy|g_simpleItems|r_forceAmbient|si_fps|g_matchProfile|g_forceModel" "$preset_home/baseoq4/openQ4Config.cfg" &&
  ! grep -q "^preset=" "$QL_WORK/q4m/prefs.conf" &&
  [[ "$(q prefs get fps)" == "config" && "$(q prefs get metal_hud)" == "1" ]]'

print -r -- 'seta cl_player_brightskin_enemy "1"' >>"$preset_home/baseoq4/openQ4Config.cfg"
ok "cleanup is one-time and preserves user in-game visibility cvars on subsequent source and prefs calls" eval '
  q source >/dev/null &&
  q prefs get >/dev/null &&
  grep -qxF '\''seta cl_player_brightskin_enemy "1"'\'' "$preset_home/baseoq4/openQ4Config.cfg"'

print -r -- 'preset=standard' >>"$QL_WORK/q4m/prefs.conf"
ok "stale preset=standard in prefs.conf is cleared without stripping user openQ4Config.cfg cvars" eval '
  q prefs get >/dev/null &&
  ! grep -q "^preset=" "$QL_WORK/q4m/prefs.conf" &&
  grep -qxF '\''seta cl_player_brightskin_enemy "1"'\'' "$preset_home/baseoq4/openQ4Config.cfg"'

cat >"$preset_home/baseoq4/autoexec.cfg" <<'CFG'
// BEGIN q4-metal managed competitive preset
exec q4m_competitive.cfg
// END q4-metal managed competitive preset
CFG
ok "managed-only autoexec.cfg is removed completely during automatic cleanup" eval '
  q prefs get >/dev/null &&
  [[ ! -e "$preset_home/baseoq4/autoexec.cfg" ]]'
rm -rf "$preset_home/baseoq4"
}

test_app() {
app="$QL_WORK/q4m/Quake 4 Native.app"
ok "checkout bundle-dry succeeds without FirstStart" env Q4M_FIRSTSTART=0 "$here/q4-metal.zsh" bundle-dry "$app"
conf="$app/Contents/Resources/launcher.conf"
plist="$app/Contents/Info.plist"
ok "bundle-dry produces launch, Info.plist, PkgInfo, launcher.conf" eval '[[ -x "$app/Contents/MacOS/launch" && -f "$plist" && -f "$app/Contents/PkgInfo" && -f "$conf" ]]'
ok "checkout Info.plist has LSSupportsGameMode, NSHighResolutionCapable, and NSDesktopFolderUsageDescription" eval '
  grep -q "<key>LSSupportsGameMode</key><true/>" "$plist" &&
  grep -q "<key>NSHighResolutionCapable</key><true/>" "$plist" &&
  grep -q "<key>NSDesktopFolderUsageDescription</key><string>Collect Logs saves its zip file to your Desktop.</string>" "$plist"'
ok "checkout launcher.conf has no Q4M_STATS, com_maxfps, GLMT_, or WINE" eval '
  ! grep -q "Q4M_STATS" "$conf" &&
  ! grep -q "com_maxfps" "$conf" &&
  ! grep -q -E "GLMT_|WINE|libglmt|opengl" "$conf" &&
  grep -q -x "args-env Q4M_LAUNCH_ARGS" "$conf"'

cat >"$app/Contents/MacOS/$EXE" <<'GAME'
#!/bin/sh
echo "MTL_HUD_ENABLED=${MTL_HUD_ENABLED:-}"
echo "Q4M_HOME=${Q4M_HOME:-}"
prev=
for a in "$@"; do
  echo "arg=$a"
  case "$prev" in fs_basepath|fs_homepath|fs_savepath|r_renderApi|com_maxfps|r_swapInterval|r_fullscreen|r_mode)
    echo "cvar:$prev=$a"
    ;;
  esac
  prev=$a
done
GAME
chmod +x "$app/Contents/MacOS/$EXE"

start_app() {
  local bundle=$1; shift
  env -i PATH="$PATH" HOME="$HOME" APPLAUNCHER_NO_ALERT=1 "$@" "$bundle/Contents/MacOS/launch" 2>&1
}

out=$(start_app "$app"); code=$?
ok "missing q4base/pak001.pk4 refuses start with alert" eval '(( code == 1 )) && has "$out" "q4base/pak001.pk4"'
}

appbundle_root="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_2210"

seed_depot() {
  make_core_paks "$appbundle_root/depot_2211/q4base" 1
  make_zip "$appbundle_root/depot_2213/q4base/zpak_english.pk4"
}

test_depot() {
snap
is "no depot initially: depot=absent" "$(value depot)" "absent"
is "no bottle initially: steam=absent" "$(value steam)" "absent"
is "ready=0 initially" "$(value ready)" "0"

mkdir -p "$appbundle_root/depot_2211/q4base"
printf '\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00' >"$appbundle_root/depot_2211/q4base/pak001.pk4"
snap
is "zero-filled pak001.pk4 reports depot=downloading" "$(value depot)" "downloading"
is "zero-filled pak001.pk4 reports depot_core_paks=0" "$(value depot_core_paks)" "0"
ok "incomplete depot refuses use depot" eval '! q use depot'

make_core_paks "$appbundle_root/depot_2211/q4base" 1
make_zip "$appbundle_root/depot_2213/q4base/zpak_english_01.pk4"
snap
is "core paks + numbered patch only reports depot_core_paks=22" "$(value depot_core_paks)" "22"
is "numbered patch alone reports depot_lang_pak=0" "$(value depot_lang_pak)" "0"
ok "missing base language archive refuses use depot without --no-lang" eval '! q use depot'

make_zip "$appbundle_root/depot_2213/q4base/zpak_english.pk4"
printf 'partial' >"$appbundle_root/depot_2213/q4base/zpak_english.pk4.part"
snap
is ".part temp file forces depot=downloading" "$(value depot)" "downloading"
rm -f "$appbundle_root/depot_2213/q4base/zpak_english.pk4.part"

make_zip "$appbundle_root/depot_2211/q4base/pak0.pk4"
snap
is "complete split depot_2211 + depot_2213 reports depot=found" "$(value depot)" "found"
is "resolved depot_dir prefers Steam.AppBundle path" "$(value depot_dir)" "$appbundle_root"
ok "use depot merges depot_2211 + depot_2213 into store" q use depot
snap
is "ready=1 after use depot" "$(value ready)" "1"
is "source=depot after use depot" "$(value source)" "depot"
is "data_lang_pak=1 after use depot" "$(value data_lang_pak)" "1"
ok "merged q4base has lowercased pak001.pk4, pak022.pk4, zpak_english.pk4 and excludes pak0.pk4" eval '
  [[ -f "$QL_WORK/q4m/data/depot/q4base/pak001.pk4" &&
     -f "$QL_WORK/q4m/data/depot/q4base/pak022.pk4" &&
     -f "$QL_WORK/q4m/data/depot/q4base/zpak_english.pk4" &&
     ! -e "$QL_WORK/q4m/data/depot/q4base/pak0.pk4" ]]'
}

test_launch() {
rm -f "$QL_WORK/q4m/logs/q4-metal.log"
out=$(start_app "$app" "Q4M_LAUNCH_ARGS=+set com_maxfps 240" "MTL_HUD_ENABLED=1"); code=$?
is "applauncher launches stand-in with exit 0" "$code" "0"
log_out="$(cat "$QL_WORK/q4m/logs/q4-metal.log" 2>/dev/null || true)"
ok "applauncher passes MTL_HUD_ENABLED=1" has "$log_out" "MTL_HUD_ENABLED=1"
ok "applauncher passes cvar:com_maxfps=240 via args-env" has "$log_out" "cvar:com_maxfps=240"
ok "applauncher passes cvar:r_renderApi=metal" has "$log_out" "cvar:r_renderApi=metal"
ok "applauncher passes cvar:r_fullscreen=1" has "$log_out" "cvar:r_fullscreen=1"
ok "applauncher passes cvar:r_mode=-2" has "$log_out" "cvar:r_mode=-2"
ok "applauncher passes cvar:r_swapInterval=0" has "$log_out" "cvar:r_swapInterval=0"
}

test_import() {
co_q4="$HOME/Library/Application Support/CrossOver/Bottles/Steam/drive_c/Program Files (x86)/Steam/steamapps/common/Quake 4"
make_core_paks "$co_q4/q4base" 0
make_zip "$co_q4/q4base/zpak_english.pk4"
printf 'seta sensitivity "2.5"\n' >"$co_q4/q4base/Quake4Config.cfg"
snap
is "CrossOver bottle detected: steam=found" "$(value steam)" "found"
is "CrossOver bottle label" "$(value bottle_source)" "CrossOver (Steam)"
is "detected_config_dir points at CrossOver q4base" "$(value detected_config_dir)" "$co_q4/q4base"
is "home_config_present stays no before explicit import" "$(value home_config_present)" "no"
ok "use steam imports from CrossOver without auto-importing config" q use steam
snap
is "home_config_present still no after use steam" "$(value home_config_present)" "no"
is "home_config_dir points to baseoq4" "$(value home_config_dir)" "$QL_WORK/q4m/home/baseoq4"
ok "explicit import-config copies Quake4Config.cfg" q import-config "$co_q4/q4base"
snap
is "home_config_present is yes after import-config" "$(value home_config_present)" "yes"
is "imported_config_from recorded" "$(value imported_config_from)" "$co_q4/q4base"

mkdir -p "$co_q4/q4max"
printf 'seta cg_simpleItems "1"\n' >"$co_q4/q4max/Quake4Config.cfg"
snap
is "config discovery prefers q4max over q4base when both exist" "$(value detected_config_dir)" "$co_q4/q4max"
rm -rf "$co_q4/q4max"

q4max_dir="$box/q4max-legacy"
mkdir -p "$q4max_dir"
printf 'bind "MOUSE1" "+attack"\r\nbind "SPACE" "+moveup"; seta r_renderApi "gl"\r\nbind "x" "say a; say b"\r\nseta sensitivity "2.4"\r\nseta m_yaw "0.022"\r\nseta m_pitch "-0.022"\r\nseta cg_fov "110"\r\nseta name "a\\"b"\r\nseta r_renderer "ARB2"; seta cg_simpleItems "1"\r\ncg_enemyModel "pro_strogg"\r\nseta cg_enemyModel "sarge"\r\nseta cg_teamModel "pro_marine"\r\nseta g_forceModel "model_player_marine_voss"\r\nseta cg_brightSkins ""\r\nseta cg_brightSkins "1"\r\nseta cg_enemyColor "green"\r\nseta cg_hitsounds "2"\r\nseta g_crosshairBlink "1"\r\nseta cg_crosshairColor "2"\r\nseta cg_railColor "green"\r\nseta cg_drawSpeed "1"\r\nseta cg_drawGun "0"\r\nseta r_ambientScale "1"\r\nseta r_fullbright "1"\r\nseta com_maxfps "125.0"\r\nseta com_machineSpec "1"\r\nseta com_videoRam "256"\r\nseta r_renderApi "gl"\r\nr_renderApi vulkan\r\nseta r_renderer "ARB2"\r\nseta r_glDriver "opengl32"\r\nseta win_xpos "120"\r\nwin_ypos 80\r\nseta fs_game "q4max"\r\nseta s_driver "dsound"\r\nseta pb_system "1"\r\n' >"$q4max_dir/q4max.cfg"
printf 'seta fs_cachepath "/old/cache"; fs_portable 1; seta fs_screenshotPath "/old/shots"\nseta fs_videoPath "/old/movies"; seta com_videoFolder "old"; seta fs_awakeningpath "/old/mod"\n' >>"$q4max_dir/q4max.cfg"
printf 'seta sensitivity "3.0"\n' >"$q4max_dir/autoexec.cfg"
printf 'map q4dm7\n' >"$q4max_dir/server.cfg"
printf 'set si_useReady 1\n' >"$q4max_dir/glmt.cfg"
rm -f "$QL_WORK/q4m/home/baseoq4/openQ4Config.cfg" "$QL_WORK/q4m/home/baseoq4/autoexec.cfg" "$QL_WORK/q4m/home/q4base/autoexec.cfg"
mkdir -p "$QL_WORK/q4m/home/baseoq4"
print -r -- 'set r_forceAmbient "1"' >"$QL_WORK/q4m/home/baseoq4/q4m_competitive.cfg"
printf '// BEGIN q4-metal managed competitive preset\nexec q4m_competitive.cfg\n// END q4-metal managed competitive preset\n' >"$QL_WORK/q4m/home/baseoq4/autoexec.cfg"
ok "import-config on directory cleans legacy preset first and translates startup cfgs one-shot without leaving q4base/autoexec.cfg or auto-running server.cfg/glmt.cfg" q import-config "$q4max_dir"
q4max_openq4="$QL_WORK/q4m/home/baseoq4/openQ4Config.cfg"
ok "Q4Max import preserves binds, sensitivity, m_yaw, m_pitch and translates legacy cvars to verified openQ4 names" eval '
  [[ -s "$q4max_openq4" && ! -e "$QL_WORK/q4m/home/baseoq4/q4m_competitive.cfg" && ! -e "$QL_WORK/q4m/home/baseoq4/q4m_imported.cfg" && ! -e "$QL_WORK/q4m/home/baseoq4/autoexec.cfg" && ! -e "$QL_WORK/q4m/home/q4base/autoexec.cfg" && ! -e "$QL_WORK/q4m/home/q4base/q4max.cfg" ]] &&
  grep -qxF '\''bind "MOUSE1" "+attack"'\'' "$q4max_openq4" &&
  grep -qxF '\''bind "SPACE" "+moveup"'\'' "$q4max_openq4" &&
  grep -qxF '\''bind "x" "say a; say b"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta sensitivity "2.4"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta sensitivity "3.0"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta m_yaw "0.022"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta m_pitch "-0.022"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_fov "110"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta ui_name "a\"b"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_simpleItems "1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_forceModel "model_player_tactical_transfer_bright"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_forceMarineModel "model_player_marine_helmeted_bright"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_forceModel "model_player_marine_voss"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta cl_player_brightskin_enemy "0"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta cl_player_brightskin_enemy "1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta cl_player_brightskin_enemy_color "0.05 1 0.22"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta cl_player_visibility_enemy_color "0.1 0.85 0.25"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta hud_hitSound "2"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta hud_crosshairHitFlash "1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta g_crosshairColor "0.1 0.85 0.25 1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta ui_hitscanTint "120 1 1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta hud_showSpeed "1"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta ui_showGun "0"'\'' "$q4max_openq4" &&
  grep -qxF '\''seta com_maxfps "125"'\'' "$q4max_openq4" &&
  [[ -s "$QL_WORK/q4m/home/q4base/server.cfg" && -s "$QL_WORK/q4m/home/q4base/glmt.cfg" ]] &&
  ! grep -qE "map q4dm7|si_useReady|sarge" "$q4max_openq4"'
ok "Q4Max import never maps r_ambientScale or r_fullbright to r_forceAmbient and strips forbidden legacy cvars" eval '
  ! grep -qiE "r_forceAmbient|r_ambientScale|r_fullbright|r_renderApi|r_renderer|r_glDriver|win_xpos|win_ypos|fs_game|fs_cachepath|fs_portable|fs_awakeningpath|fs_screenshotPath|fs_videoPath|com_videoFolder|s_driver|pb_system|com_machineSpec|com_videoRam" "$q4max_openq4"'
printf 'seta r_forceAmbient "0.5"\n' >"$q4max_dir/ambient-only.cfg"
ok "Q4Max import still maps explicit r_forceAmbient cleanly" eval '
  q import-config "$q4max_dir/ambient-only.cfg" && grep -qxF '\''seta r_forceAmbient "0.5"'\'' "$q4max_openq4"'
is "Q4Max import synced com_maxfps 125.0 to launcher pref fps=125" "$(q prefs get fps)" "125"
printf 'seta com_maxfps "200"\n' >"$q4max_dir/custom-fps.cfg"
ok "Q4Max import with custom com_maxfps 200 switches launcher pref to config" eval '
  q import-config "$q4max_dir/custom-fps.cfg" && [[ "$(q prefs get fps)" == "config" ]]'
printf 'seta com_maxfps "0"\n' >"$q4max_dir/uncapped-fps.cfg"
ok "Q4Max import with com_maxfps 0 switches launcher pref to uncapped" eval '
  q import-config "$q4max_dir/uncapped-fps.cfg" && [[ "$(q prefs get fps)" == "uncapped" ]]'
ok "legacy preset cleanup defers safely when Quake 4 client is running" eval '
  zsh -c '\''
    set -euo pipefail
    setopt extendedglob
    eval "$(sed -n "/^typeset -ga Q4M_COMPETITIVE_CVARS=/,/^)/p;/^q4m_is_competitive_cvar()/,/^}/p;/^q4m_is_managed_preset_exec_line()/,/^}/p;/^q4m_has_managed_preset_hook()/,/^}/p;/^q4m_strip_managed_preset_hook()/,/^}/p;/^q4m_cleanup_legacy_preset()/,/^}/p" "'"$here"'/q4-metal.zsh")"
    q4m_kv_set() { print -r -- "WROTE" >"'"$box"'/running-cleanup-pref"; }
    q4m_client_running() { return 0; }
    Q4M_WORK="'"$box"'/running-cleanup"
    Q4M_HOME="$Q4M_WORK/home"
    Q4M_PREFS_CONF="$Q4M_WORK/prefs.conf"
    mkdir -p "$Q4M_HOME/baseoq4"
    print -r -- "set r_forceAmbient \"1\"" >"$Q4M_HOME/baseoq4/q4m_competitive.cfg"
    print -r -- "seta hud_showSpeed \"1\"" >"$Q4M_WORK/preset-backup.cfg"
    print -r -- "preset=competitive" >"$Q4M_PREFS_CONF"
    q4m_cleanup_legacy_preset &&
    [[ -f "$Q4M_HOME/baseoq4/q4m_competitive.cfg" && -f "$Q4M_WORK/preset-backup.cfg" && ! -e "'"$box"'/running-cleanup-pref" ]]
  '\'''

ok "check folder rejects our own store copy" eval 'q check folder "$QL_WORK/q4m/data/depot" | grep -Fx "folder_state=missing"'
manual="$box/manual-q4"
make_core_paks "$manual/q4base" 0
make_zip "$manual/q4base/zpak_english.pk4"
ok "check folder accepts valid retail folder" eval 'q check folder "$manual" | grep -Fx "folder_state=ok"'
ok "use folder imports manual folder" q use folder "$manual"
snap
is "source=folder after use folder" "$(value source)" "folder"
mkdir -p "$QL_WORK/q4m/data/imported/q4max"
make_zip "$QL_WORK/q4m/data/imported/q4max/zz-q4max-media-082.pk4"
ok "re-importing q4base-only folder preserves existing store q4max/*.pk4" eval '
  q use folder "$manual" && [[ -f "$QL_WORK/q4m/data/imported/q4max/zz-q4max-media-082.pk4" ]]'
mkdir -p "$manual/q4max"
make_zip "$manual/q4max/zz-q4max-game-082.pk4"
ok "use folder imports sibling q4max/*.pk4 and accounts for mod bytes in import_total" eval '
  q use folder "$manual" &&
  [[ -f "$QL_WORK/q4m/data/imported/q4max/zz-q4max-game-082.pk4" ]] &&
  total=$(grep -E "^import_total=" "$QL_WORK/q4m/data/source.conf" | cut -d= -f2) &&
  actual=$(cat "$QL_WORK/q4m/data/imported"/q4base/*.pk4 "$QL_WORK/q4m/data/imported"/q4max/*.pk4 | wc -c | tr -d " ") &&
  [[ "$total" == "$actual" ]]'
starter_clean="$box/starter clean/baseoq4"
ok "Starter Config works on a clean home with all 38 cvars (including ui_showGun 1) and zero python3/perl/shasum" eval '
  Q4M_HOME="${starter_clean:h}" q apply-defaults &&
  state="$(Q4M_HOME="${starter_clean:h}" q source)" &&
  [[ "$(value starter_config_applied)" == 1 ]] &&
  [[ "$(value home_config_present)" == yes ]] &&
  [[ -z "$(value imported_config_from)" ]] &&
  [[ "$(q prefs get fps)" == 240 ]] &&
  grep -qxF '\''seta g_fov "105"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_viewKick "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta ui_showGun "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta ui_autoSwitch "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta ui_autoSwitchDefaultMigrated "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta ui_autoReload "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta ui_hitscanTint "30 1 1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_crosshairSize "24"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_crosshairColor "1 0 0.5 1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_crosshairCustom "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_hitFeedback "2"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_hitMarker "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_hitMarkerScale "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_hitSound "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_damageNumbers "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_damageNumberStyle "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_damageNumberScale "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_itemTimers "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_crosshairNames "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_crosshairHitFlash "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_crosshairAmmo "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_teamLocations "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta hud_scorePlums "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_forceModel "model_player_marine"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_forceStroggModel "model_player_tactical_transfer_bright"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta r_shadows "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta r_lightDetailLevel "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta r_swapInterval "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta r_gamma "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta r_brightness "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta com_maxfps "240"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta si_fps "240"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta g_matchProfile "competitive_q4max_240"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta m_filter "0"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta m_smooth "1"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta m_yaw "0.022"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta m_pitch "0.022"'\'' "$starter_clean/openQ4Config.cfg" &&
  grep -qxF '\''seta m_invertLook "0"'\'' "$starter_clean/openQ4Config.cfg"'

starter="$QL_WORK/q4m/home/baseoq4"
mkdir -p "$starter"
printf '%s\r\n' \
  'bind "w" "+forward"' \
  'bind "MOUSE1" "+attack"' \
  'bind "k" "say g_fov test"' \
  'seta sensitivity "2.75"' \
  'seta ui_name "PlayerOne"' \
  'seta ui_clan "TAG"' \
  'seta password "SecretServerPw"' \
  'seta g_password "SecretGamePw"' \
  'seta net_serverRemoteConsolePassword "SecretRconPw"' \
  'set G_FOV 95' \
  'seta ui_showGun "0"' \
  'seta com_maxfps "125"' \
  'r_shadows 1' \
  'seta "g_forceModel" "old_model"' \
  >"$starter/openQ4Config.cfg"
printf '%s\n' \
  '// keep user autoexec comment' \
  'g_fov 85' \
  'set ui_showGun "0"' \
  'seta g_forceStroggModel "old_strogg"' \
  'bind "x" "+attack"' \
  >"$starter/autoexec.cfg"
cp "$starter/openQ4Config.cfg" "$box/starter-orig-openQ4Config.cfg"
cp "$starter/autoexec.cfg" "$box/starter-orig-autoexec.cfg"
q prefs set fps=125 >/dev/null

print -r -- blocked >"$box/blocked-work"
ok "Starter Config refuses a failed backup without changing settings" eval '
  ! Q4M_WORK="$box/blocked-work" Q4M_HOME="$QL_WORK/q4m/home" q apply-defaults &&
  cmp "$box/starter-orig-openQ4Config.cfg" "$starter/openQ4Config.cfg" &&
  cmp "$box/starter-orig-autoexec.cfg" "$starter/autoexec.cfg"'

mkdir -p "$box/fake-ps"
printf '#!/bin/sh\necho "%s/Contents/MacOS/%s +map q4dm1"\n' "$app" "$EXE" >"$box/fake-ps/ps"
chmod +x "$box/fake-ps/ps"
ok "Starter Config refuses while Quake 4 client is running without modifying settings" eval '
  ! PATH="$box/fake-ps:$RUNTIME_PATH" Q4M_APP="$app" "$here/q4-metal.zsh" apply-defaults >/dev/null 2>&1 &&
  cmp "$box/starter-orig-openQ4Config.cfg" "$starter/openQ4Config.cfg" &&
  cmp "$box/starter-orig-autoexec.cfg" "$starter/autoexec.cfg"'

sym_home="$box/starter-sym"
mkdir -p "$sym_home/baseoq4"
print -r -- 'untouched' >"$box/sym-target.cfg"
ln -s "$box/sym-target.cfg" "$sym_home/baseoq4/openQ4Config.cfg"
ok "Starter Config refuses symlinked openQ4Config.cfg without touching target" eval '
  ! Q4M_HOME="$sym_home" q apply-defaults &&
  [[ "$(cat "$box/sym-target.cfg")" == untouched ]]'

mkdir -p "$box/fixed-date"
printf '#!/bin/sh\necho 2026-12-12-123456\n' >"$box/fixed-date/date"
chmod +x "$box/fixed-date/date"
starter_backup="$QL_WORK/q4m/backups/config-2026-12-12-123456"
mkdir -p "$starter_backup"
print -r -- keep >"$starter_backup/openQ4Config.cfg"
ok "Starter Config backs up existing configs with collision suffixes, preserves player data, strips autoexec conflicts, syncs fps=240, and is idempotent on repeat apply" eval '
  PATH="$box/fixed-date:$RUNTIME_PATH" "$here/q4-metal.zsh" apply-defaults >/dev/null 2>&1 &&
  grep -qx keep "$starter_backup/openQ4Config.cfg" &&
  cmp "$box/starter-orig-openQ4Config.cfg" "$starter_backup-1/openQ4Config.cfg" &&
  cmp "$box/starter-orig-autoexec.cfg" "$starter_backup-1/autoexec.cfg" &&
  [[ "$(q prefs get fps)" == 240 ]] &&
  snap &&
  [[ "$(value starter_config_applied)" == 1 ]] &&
  [[ -z "$(value imported_config_from)" ]] &&
  PATH="$box/fixed-date:$RUNTIME_PATH" "$here/q4-metal.zsh" apply-defaults >/dev/null 2>&1 &&
  cmp "$starter_backup-2/openQ4Config.cfg" "$starter/openQ4Config.cfg" &&
  [[ "$(grep -iEc '\''^[[:space:]]*(seta|set|sets|setu)?[[:space:]]*"?g_fov"?[[:space:]]'\'' "$starter/openQ4Config.cfg")" == 1 ]] &&
  [[ "$(grep -ic ui_showGun "$starter/openQ4Config.cfg")" == 1 ]] &&
  grep -qxF '\''seta ui_showGun "1"'\'' "$starter/openQ4Config.cfg" &&
  grep -qxF '\''seta g_fov "105"'\'' "$starter/openQ4Config.cfg" &&
  grep -qxF '\''seta com_maxfps "240"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''bind "w" "+forward"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''bind "MOUSE1" "+attack"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''bind "k" "say g_fov test"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta sensitivity "2.75"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta ui_name "PlayerOne"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta ui_clan "TAG"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta password "SecretServerPw"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta g_password "SecretGamePw"'\'' "$starter/openQ4Config.cfg" &&
  grep -qF '\''seta net_serverRemoteConsolePassword "SecretRconPw"'\'' "$starter/openQ4Config.cfg" &&
  grep -qxF '\''// keep user autoexec comment'\'' "$starter/autoexec.cfg" &&
  grep -qxF '\''bind "x" "+attack"'\'' "$starter/autoexec.cfg" &&
  ! grep -qiE "g_fov|ui_showGun|g_forceStroggModel" "$starter/autoexec.cfg" &&
  q source >/dev/null &&
  grep -qxF '\''seta g_forceModel "model_player_marine"'\'' "$starter/openQ4Config.cfg"'

ok "import-config after Starter Config clears starter_config_applied" eval '
  q import-config "$co_q4/q4base" &&
  snap &&
  [[ "$(value starter_config_applied)" == 0 ]] &&
  [[ "$(value imported_config_from)" == "$co_q4/q4base" ]]'

ok "FirstStart backend commands invoked zero python3, perl, or shasum" eval '[[ ! -s "$box/forbidden-tools.calls" ]]'
}

make_map_paks() {
  python3 - "$1" <<'PY'
import pathlib, stat, sys, zipfile
out = pathlib.Path(sys.argv[1])
for sub in ("pack", "folder", "nested/q4base", "bad"):
    (out / sub).mkdir(parents=True, exist_ok=True)
def pak(rel, extra=(), maps=("maps/mp/test.map",)):
    with zipfile.ZipFile(out / rel, "w", zipfile.ZIP_DEFLATED) as zf:
        for name in maps:
            zf.writestr(name, "Version 3\n" + rel)
        for name, data, *mode in extra:
            info = zipfile.ZipInfo(name)
            info.create_system = 3
            info.external_attr = (mode[0] if mode else stat.S_IFREG | 0o755) << 16
            zf.writestr(info, data)
for i in (1, 2):
    pak(f"pack/map_pack{i}.pk4", [("textures/t.tga", b"\0" * 64)])
pak("map_one.pk4", [("def/", b"", stat.S_IFDIR | 0o755), ("def/test.def", "mapDef mp/test {}")])
pak("map (1).pk4")
pak("read_only.pk4", [("textures/", "", stat.S_IFDIR | 0o755), ("textures/r/", "", stat.S_IFDIR | 0o555), ("textures/r/a.tga", b"x")])
pak("folder/map_a.pk4")
pak("folder/Map B.PK4")
pak("nested/q4base/map_c.pk4")
for name in ("pak001.pk4", "zpak_english.pk4", "q4cmp_pak001.pk4"):
    pak(f"folder/{name}")
pak("folder/textures_only.pk4", [("textures/t.tga", b"x")], ())
bad = {
    "symlink": [("maps/mp/link.map", "/etc/passwd", stat.S_IFLNK | 0o777)],
    "fifo": [("maps/mp/fifo", "", stat.S_IFIFO | 0o644)],
    "traversal": [("../../evil.cfg", "x")],
    "absolute": [("/tmp/evil.cfg", "x")],
    "backslash": [("maps\\..\\evil.cfg", "x")],
    "drive": [("C:/evil.cfg", "x")],
    "dylib": [("gamex86.dylib", "x")],
    "dll": [("bin/GAMEX86.DLL", "x")],
    "appdir": [("Fun.app/Contents/Info.plist", "x")],
    "script": [("maps/run.sh", "x")],
    "elf": [("textures/a.tga", b"\x7fELF\x02\x01")],
    "macho": [("textures/b.tga", b"\xcf\xfa\xed\xfe\x07\0\0\x01")],
    "fat": [("textures/c.tga", b"\xca\xfe\xba\xbe\0\0\0\x02")],
    "pe": [("textures/d.tga", b"MZ\x90\0")],
    "shebang": [("textures/e.txt", "#!/bin/sh\n")],
    "hidden_exec": [("textures/h/", "", stat.S_IFDIR | 0o300), ("textures/h/a.tga", b"\xcf\xfa\xed\xfe")],
    "duplicate": [("maps/mp/TEST.map", "x")],
}
for name, extra in bad.items():
    pak(f"bad/{name}.pk4", extra)
pak("no_map.pk4", [("textures/t.tga", b"x")], ())
data = bytearray((out / "map_one.pk4").read_bytes())
data[45] ^= 0xFF
(out / "bad/corrupt.pk4").write_bytes(data)
(out / "bad/truncated.pk4").write_bytes((out / "map_one.pk4").read_bytes()[:-30])
(out / "bad/not_zip.pk4").write_text("<html>404</html>")
PY
}

map_pack() (
  export PATH="$box/map-curl:$RUNTIME_PATH"
  zsh -c '
    script=$1 pack=$2; shift 2
    source "$script" status >/dev/null
    Q4M_MAP_PACK=()
    for f in "$pack"/*.pk4; do
      Q4M_MAP_PACK+=("${f:t}|$(q4m_file_size "$f")|$(q4m_sha256 "$f")|https://maps.invalid/${f:t}")
    done
    "$@"
  ' map-pack "$here/q4-metal.zsh" "$maps/pack" "$@" 2>&1
)
tree_of() { (cd "$1" && find . \( -type f -o -type l \) -exec cksum {} + | LC_ALL=C sort); }

test_maps() {
local maps="$box/maps" served="$box/served" home="$QL_WORK/q4m/home/q4base" store="$QL_WORK/q4m/data" app="$box/maps.app" out before name
make_map_paks "$maps"
mkdir -p "$served" "$box/map-curl" "$box/maps-ps" "$store/depot/q4base" "$home"
print -r -- retail >"$store/depot/q4base/pak001.pk4"
cp "$maps/pack/"*.pk4 "$served/"
cat >"$box/map-curl/curl" <<SH
#!/bin/sh
while [ \$# -gt 0 ]; do
  case "\$1" in -o) out=\$2; shift ;; https://maps.invalid/*) url=\$1 ;; esac
  shift
done
echo "\$url" >>"$box/map-curl.calls"
cp "$served/\${url##*/}" "\$out" 2>/dev/null || exit 22
SH
printf '#!/bin/sh\necho "%s/Contents/MacOS/%s +map q4dm1"\n' "$app" "$EXE" >"$box/maps-ps/ps"
chmod +x "$box/map-curl/curl" "$box/maps-ps/ps"
before="$(tree_of "$store")"

ok "every pinned map has a file name, size, SHA-256 and URL" zsh -c '
  source "$1" status >/dev/null
  (( $#Q4M_MAP_PACK == 7 )) || exit 1
  for entry in "${Q4M_MAP_PACK[@]}"; do
    [[ "$entry" == map_[A-Za-z0-9_]##.pk4\|[1-9][0-9]#\|[0-9a-f](#c64)\|https://?* ]] || exit 1
  done' pins "$here/q4-metal.zsh"

print -r -- tampered >"$served/map_pack2.pk4"
out="$(map_pack cmd_install_map_pack)"
ok "map pack fails closed on a bad checksum" has "$out" "map_pack2.pk4 does not match its expected checksum"
is "a bad checksum installs no maps and leaves no stage or lock" "$(ls -A "$home"; ls "$store")" "depot"
cp "$maps/pack/map_pack2.pk4" "$served/"
python3 - "$served/map_pack2.pk4" <<'PY'
import sys
data = bytearray(open(sys.argv[1], "rb").read())
data[40] ^= 1
open(sys.argv[1], "wb").write(data)
PY
ok "map pack fails closed on a same-size file with a changed byte" eval 'has "$(map_pack cmd_install_map_pack)" "does not match its expected checksum" && [[ -z "$(ls -A "$home")" ]]'
rm "$served/map_pack2.pk4"
ok "map pack fails closed when a download fails" eval 'has "$(map_pack cmd_install_map_pack)" "could not be downloaded" && [[ -z "$(ls -A "$home")" ]]'
cp "$maps/bad/elf.pk4" "$maps/pack/map_pack3.pk4"
cp "$maps/pack/"*.pk4 "$served/"
ok "map pack rejects an executable even when the checksum matches" eval 'has "$(map_pack cmd_install_map_pack)" "contains an executable file" && [[ -z "$(ls -A "$home")" ]]'
rm "$maps/pack/map_pack3.pk4"

print -r -- older >"$home/map_pack1.pk4"
ok "map pack installs verified maps" map_pack cmd_install_map_pack
ok "installed maps match the source files" eval 'cmp "$maps/pack/map_pack1.pk4" "$home/map_pack1.pk4" && cmp "$maps/pack/map_pack2.pk4" "$home/map_pack2.pk4"'
ok "a different map with the same name is backed up" eval '[[ "$(cat "$QL_WORK"/q4m/backups/maps-*/map_pack1.pk4)" == older ]]'
is "status counts the installed pack" "$(map_pack cmd_source | grep '^map_pack')" $'map_pack_installed=2\nmap_pack_total=2'
: >"$box/map-curl.calls"
ok "reinstalling the pack downloads nothing" eval 'has "$(map_pack cmd_install_map_pack)" "already installed" && [[ ! -s "$box/map-curl.calls" ]]'
snap
is "status reports the pinned pack as not installed" "$(value map_pack_installed)/$(value map_pack_total)" "0/7"

ok "import-maps imports one .pk4" q import-maps "$maps/map_one.pk4"
ok "the imported file is identical" cmp "$maps/map_one.pk4" "$home/map_one.pk4"
out="$(q import-maps "$maps/folder")"
ok "import-maps imports a folder and names what it skipped" eval 'has "$out" "imported 2 map file(s)" && has "$out" "pak001.pk4" && has "$out" "zpak_english.pk4" && has "$out" "q4cmp_pak001.pk4" && has "$out" "textures_only.pk4"'
ok "folder import adds only the custom maps" eval '[[ -f "$home/map_a.pk4" && -f "$home/Map B.PK4" && ! -e "$home/pak001.pk4" && ! -e "$home/zpak_english.pk4" && ! -e "$home/textures_only.pk4" ]]'
ok "import-maps finds q4base inside a folder" eval 'q import-maps "$maps/nested" && [[ -f "$home/map_c.pk4" ]]'
ok "importing the same maps again changes nothing" eval 'has "$(q import-maps "$maps/folder")" "imported 0 map file(s)"'

ok "a pack with read-only folders imports and leaves no stage or lock" eval '
  q import-maps "$maps/read_only.pk4" && cmp "$maps/read_only.pk4" "$home/read_only.pk4" &&
  [[ -z "$(ls -Ad "$home"/.maps.* 2>/dev/null)" && ! -e "$store/busy" ]]'
print -r -- older >"$home/map (1).pk4"
ok "a replaced map with parentheses in its name is backed up" eval '
  q import-maps "$maps/map (1).pk4" && cmp "$maps/map (1).pk4" "$home/map (1).pk4" &&
  [[ "$(cat "$QL_WORK"/q4m/backups/maps-*/"map (1).pk4")" == older ]]'
rm "$home/map (1).pk4"
ln -s "$maps/map_one.pk4" "$home/map (1).pk4"
ok "a symlink with parentheses in its name is never replaced" eval 'has "$(q import-maps "$maps/map (1).pk4")" "Cannot replace" && [[ -L "$home/map (1).pk4" ]]'
rm "$home/map (1).pk4"

before_home="$(tree_of "$home")"
for name in "$maps"/bad/*.pk4; do
  out="$(q import-maps "$name")"
  [[ "${name:t}" != hidden_exec.pk4 ]] || ok "an executable in an unreadable folder is found" has "$out" "contains an executable file"
  ok "import-maps rejects ${name:t}" eval '[[ "$out" == *"${name:t} was rejected:"* && "$(tree_of "$home")" == "$before_home" ]]'
done
ln -s "$maps/map_one.pk4" "$maps/bad/linked.pk4"
ok "import-maps rejects a symlinked file" eval 'has "$(q import-maps "$maps/bad/linked.pk4")" "symlink" && [[ ! -e "$home/linked.pk4" ]]'
mkdir "$maps/mixed"
cp "$maps/map_one.pk4" "$maps/mixed/a_good.pk4"; cp "$maps/bad/dll.pk4" "$maps/mixed/z_bad.pk4"
ok "one bad file in a folder imports nothing" eval 'has "$(q import-maps "$maps/mixed")" "z_bad.pk4 was rejected" && [[ "$(tree_of "$home")" == "$before_home" ]]'
ok "import-maps refuses a retail pak, a pack without a map, other files and missing paths" eval '
  has "$(q import-maps "$maps/folder/pak001.pk4")" "is a game file" &&
  has "$(q import-maps "$maps/no_map.pk4")" "does not contain a Quake 4 map" &&
  has "$(q import-maps "$here/q4-metal.zsh")" "Choose a .pk4" &&
  has "$(q import-maps "$maps/missing")" "does not exist" &&
  ! q import-maps &&
  [[ "$(tree_of "$home")" == "$before_home" ]]'

ok "map commands refuse while Quake 4 is running" eval '
  has "$(PATH="$box/maps-ps:$RUNTIME_PATH" Q4M_APP="$app" "$here/q4-metal.zsh" import-maps "$maps/bad/../map_one.pk4" 2>&1)" "Quake 4 is running" &&
  has "$(PATH="$box/maps-ps:$RUNTIME_PATH" Q4M_APP="$app" "$here/q4-metal.zsh" install-map-pack 2>&1)" "Quake 4 is running"'
print -r -- "use-depot $$" >"$store/busy"
ok "map commands refuse during another operation and keep its lock" eval '
  has "$(q import-maps "$maps/map_one.pk4")" "Another operation" && has "$(q install-map-pack)" "Another operation" && [[ -f "$store/busy" ]]'
rm "$store/busy"
mkdir -p "$box/linked-home" "$box/link-target"
ln -s "$box/link-target" "$box/linked-home/q4base"
ok "map commands refuse a symlinked maps folder" eval '
  has "$(Q4M_HOME="$box/linked-home" q import-maps "$maps/map_one.pk4")" "safely" && [[ -z "$(ls -A "$box/link-target")" ]]'
rm "$home/map_one.pk4"; print -r -- keep >"$box/link-target/file"; ln -s "$box/link-target/file" "$home/map_one.pk4"
ok "import-maps never replaces a symlink" eval 'has "$(q import-maps "$maps/map_one.pk4")" "Cannot replace" && [[ "$(cat "$box/link-target/file")" == keep ]]'

is "map commands leave the retail store untouched, so si_pure 1 servers see the same paks" "$(tree_of "$store")" "$before"
ok "map commands leave no stage behind" eval '[[ -z "$(ls -Ad "$home"/.maps.* 2>/dev/null)" ]]'
ok "map commands invoked zero python3, perl, or shasum" eval '[[ ! -s "$box/forbidden-tools.calls" ]]'
}

test_release_layout() {
ok "release_check --dry passes" zsh "$repo/scripts/release/quake4-native.zsh" release_check --dry

rel_app="$box/Quake 4 Native.app"
ok "release bundle-dry stages complete release layout" env Q4M_BUNDLE=app Q4M_APP="$rel_app" "$here/q4-metal.zsh" bundle-dry "$rel_app"
ok "release launcher.conf has zero build-host paths" eval '! grep -q -E "(^|[=| ])/(Users|home|private|tmp|var)/" "$rel_app/Contents/Resources/launcher.conf"'
check_macho_scans() (
  set -euo pipefail
  unset ROOT
  source "$here/release/quake4-native.zsh"
  uname() { print Darwin; }
  plutil() { return 0; }
  padding() { awk 'BEGIN { for (i=0;i<50000;i++) print "ordinary_symbol" }'; }
  otool() { print OpenGL.framework; padding; }
  nm() { print _SDL_GL_CreateContext; padding; }
  strings() { print MTLCompileOptions; padding; }
  local bin="$rel_app/Contents/MacOS/openQ4-client_arm64" out
  touch "$bin"
  out=$(release_check "$rel_app")
  [[ "$out" == *"forbidden library dependency in Contents/MacOS/openQ4-client_arm64"* &&
     "$out" == *"forbidden undefined GL/Vulkan/glmt symbol"* &&
     "$out" == *"runtime shader compilation token"* &&
     "$out" != *"missing release notes"* ]] || return 1
  nm() { print _glucose; }
  otool() { print Metal.framework; }
  strings() { print ordinary; }
  out=$(release_check "$rel_app")
  [[ "$out" != *"forbidden library"* && "$out" != *"forbidden undefined"* && "$out" != *"runtime shader"* ]] || return 1
  nm() { return 1; }
  out=$(release_check "$rel_app")
  [[ "$out" == *"failed to scan with nm -u"* ]]
)
ok "release_check scans long Darwin streams and column-zero symbols" check_macho_scans
ok "release_check reports invalid arguments" eval '
  out=$(zsh "$here/release/quake4-native.zsh" release_check "$box/no-app" 2>&1)
  [[ $? == 1 && "$out" == *"usage: release_check"* ]]'
check_restage() (
  eval "$(sed -n '/^q4m_can_restage()/,/^}/p' "$here/q4-metal.zsh")"
  Q4M_BUNDLE=shared
  q4m_launcher_conf() { cat "$rel_app/Contents/Resources/launcher.conf"; }
  local copy="$box/restage"
  mkdir -p "$copy/Contents/"{MacOS,Resources}
  cp "$rel_app/Contents/Resources/launcher.conf" "$copy/Contents/Resources/"
  cp "$rel_app/Contents/MacOS/launch" "$copy/Contents/MacOS/FirstStart"
  print current > "$copy/Contents/Resources/.q4m-swift-stamp"
  q4m_can_restage "$copy" current || return 1
  q4m_can_restage "$copy" stale && return 1
  print checkout >> "$copy/Contents/Resources/launcher.conf"
  ! q4m_can_restage "$copy" current
)
ok "fast restage requires current Swift inputs and the shared launcher" check_restage
ok "release source/ carries LGPL applauncher.c and applauncher_handover.h" eval '[[ -s "$rel_app/Contents/Resources/source/applauncher/applauncher.c" && -s "$rel_app/Contents/Resources/source/applauncher/applauncher_handover.h" ]]'

mut="$box/mut.app"
cp -R "$rel_app" "$mut"
print -r -- "env Q4M_STATS=100" >>"$mut/Contents/Resources/launcher.conf"
ok "release_check catches Q4M_STATS in launcher.conf" eval '
  out=$(zsh -fc "ROOT=\"$repo\"; source \"$repo/scripts/release/quake4-native.zsh\"; _q4n_check_bundle_common \"$mut\" 1")
  [[ "$out" == *"Q4M_STATS"* ]]'

rm -rf "$mut" && cp -R "$rel_app" "$mut"
rm -f "$mut/Contents/Resources/Licenses/QUAKE-4-SDK-EULA.rtf"
ok "release_check catches missing QUAKE-4-SDK-EULA.rtf" eval '
  out=$(zsh -fc "ROOT=\"$repo\"; source \"$repo/scripts/release/quake4-native.zsh\"; _q4n_check_bundle_common \"$mut\" 1")
  [[ "$out" == *"QUAKE-4-SDK-EULA.rtf"* ]]'

rm -rf "$mut" && cp -R "$rel_app" "$mut"
rm -f "$mut/Contents/Resources/source/OPENQ4_COMMIT"
ok "release_check catches missing Contents/Resources/source/OPENQ4_COMMIT" eval '
  out=$(zsh -fc "ROOT=\"$repo\"; source \"$repo/scripts/release/quake4-native.zsh\"; _q4n_check_bundle_common \"$mut\" 1")
  [[ "$out" == *"OPENQ4_COMMIT"* ]]'

rm -rf "$mut" && cp -R "$rel_app" "$mut"
rm -f "$mut/Contents/Resources/source/applauncher/applauncher.c"
ok "release_check catches missing Contents/Resources/source/applauncher/applauncher.c" eval '
  out=$(zsh -fc "ROOT=\"$repo\"; source \"$repo/scripts/release/quake4-native.zsh\"; _q4n_check_bundle_common \"$mut\" 1")
  [[ "$out" == *"applauncher.c"* ]]'
}

test_collect_logs() {
cl_box="$box/collect sandbox"
cl_logs="$cl_box/logs"
cl_home="$cl_box/home"
cl_work="$cl_box/work"
cl_diag="$cl_box/diag"
cl_dest="$cl_box/desktop out"
cl_app="$cl_box/Quake 4 Native.app"
mkdir -p "$cl_logs" "$cl_home/baseoq4" "$cl_home/q4base" "$cl_work/data" "$cl_diag" "$cl_app/Contents/Resources" "$cl_app/Contents/MacOS"
print -r -- "version 1.0.0" >"$cl_app/Contents/Resources/VERSION"
print -r -- "openq4 a7de5978" >>"$cl_app/Contents/Resources/VERSION"
cat >"$cl_app/Contents/Info.plist" <<'PLIST'
<dict>
  <key>CFBundleShortVersionString</key><string>1.0.0</string>
  <key>CFBundleVersion</key><string>1.0.0</string>
</dict>
PLIST
print -r -- "metal_hud=1" >"$cl_work/prefs.conf"
print -r -- "fps=240" >>"$cl_work/prefs.conf"
print -r -- "debug_logging=1" >>"$cl_work/prefs.conf"
print -r -- "source=depot" >"$cl_work/data/source.conf"
print -r -- "source_path=$HOME/Library/Application Support/Steam/depot" >>"$cl_work/data/source.conf"
print -r -- "source_label=Steam (macOS)" >>"$cl_work/data/source.conf"

fake_steam64="7656119""8012345678"
cat >"$cl_logs/q4-metal.log" <<EOF
=== 2026-12-10 00:10:00 $HOME/Quake 4 Native.app/Contents/MacOS/openQ4-client_arm64 +connect 203.0.113.42:28004
user=/Users/aliceplayer/game aliceplayer Alice Quake host=alices-studio.local
steam=$fake_steam64 steam3=[U:1:123456] email=alice@example.org ipv6=[2001:db8::42]:28004 IPv6:2001:db8::99 ip:fe80::7
^c900StroggHunter^0 entered the game
ImportedNick entered the game
^c900StroggHunter^0: meet me at rail, my discord is strogg#1234
(StroggHunter): team chat secret callout
say private lobby chat
sayTeam drop mega
^3WARNING: shader missing
loopback=127.0.0.1 version=v1.2.3.4
password=SuperSecret1 token: "TokSecret3"
seta net_serverRemoteConsolePassword "RconSecret2"
seta cdkey "ABCD-1234-EFGH-5678"
Serial Number: C02XYZ123456
q4m: device=Apple M5 Max family=apple7+ metal3 mode=layer size=3840x2160 samples=4 depth=memoryless ring=64MB alloc_bytes=104857600 presenter_threads=1
q4m: pipeline warmup built=24 cached=12 samples=4 archive=~/Library/Caches/Quakes on Mac/q4m.metallib.bin
q4m: stats frames=1000 fps=240.0 gpu_avg=1.20ms gpu_p99=1.80ms gpu_worst=2.10ms flip_p50=0.85ms flip_p99=1.20ms shown=1000 dropped=1 late=2 draws=15000 pso_after_frame1=0 prog_skip=0 ring_hw=1048576 alloc=220.50MB (231211008)
q4m: stats frames=1000 fps=238.0 gpu_avg=1.40ms gpu_p99=2.00ms gpu_worst=2.40ms flip_p50=0.95ms flip_p99=1.55ms shown=998 dropped=2 late=3 draws=16000 pso_after_frame1=0 prog_skip=0 ring_hw=2097152 alloc=242.25MB (254017536)
q4m: shutdown frames=2000 pso_after_frame1=0 prog_skip=0 restarts=1 alloc_bytes=4194304 presenter_threads=0
EOF
print -r -- "older session 1 from $HOME/prev" >"$cl_logs/q4-metal.log.1"
print -r -- "older session 2 from alice@example.org" >"$cl_logs/q4-metal.log.2"
print -r -- "flip header\n0 1.0 2.0" >"$cl_logs/q4-flip-trace.log"
print -r -- "flip prev 1" >"$cl_logs/q4-flip-trace.log.1"
cat >"$cl_home/baseoq4/qconsole.log" <<EOF
console line $HOME/cfg ip=198.51.100.7
^c900StroggHunter^0: console chat secret
say_team drop quad
^c900StroggHunter^0 connected
EOF

cat >"$cl_home/baseoq4/openQ4Config.cfg" <<'CFG'
bind w "+forward"
bind t "say private team callout"
seta ui_name "^c900StroggHunter^0"
seta password "CfgPassword1"
seta net_serverRemoteConsolePassword "CfgRcon1"
seta cdkey "CFG-CDKEY-9999"
seta cl_connect "198.51.100.9:28004"
seta r_mode "-2"
seta r_fullscreen "1"
seta r_gamma "1.2"
seta r_multiSamples "4"
seta r_skipAmbient "0"
seta r_badpath "/Users/aliceplayer/secret"
seta r_badip "203.0.113.99"
seta image_anisotropy "16"
seta com_maxfps "240"
seta com_fixedTic "0"
seta com_preciseTic "1"
seta in_mouse "1"
seta m_smooth "1"
seta g_fov "105"
seta ui_showGun "1"
CFG
cat >"$cl_home/q4base/Quake4Config.cfg" <<'CFG'
seta ui_name "ImportedNick"
seta r_swapInterval "0"
seta ui_clan "SecretClan"
CFG

cat >"$cl_diag/openQ4-client_arm64-2026-12-10-001000.ips" <<'IPS'
{"procPath":"\/Users\/aliceplayer\/Applications\/Quake 4 Native.app\/Contents\/MacOS\/openQ4-client_arm64","bug_type":"309"}
IPS
cat >"$cl_diag/FirstStart_2026-12-10_alices-studio.spin" <<'SPIN'
Path: /Applications/Quake 4 Native.app/Contents/MacOS/FirstStart
Host: alices-studio.local
SPIN
cat >"$cl_diag/FirstStart-other-app.ips" <<'IPS'
{"procPath":"/Applications/Quake Live Native.app/Contents/MacOS/FirstStart"}
IPS
print -r -- '{"procPath":"/Applications/Safari.app/Contents/MacOS/Safari"}' >"$cl_diag/Safari-2026-12-10.ips"
print -r -- '{"procPath":"/Applications/Quake 4 Native.app/Contents/MacOS/openQ4-client_arm64"}' >"$cl_diag/openQ4-client_arm64-old.ips"
touch -t 202001010000 "$cl_diag/openQ4-client_arm64-old.ips"
print -r -- 'bearer eyJ1234567890' >"$cl_diag/openQ4-client_arm64-leaked.ips"

cl_unified="$cl_box/fake-log"
cat >"$cl_unified" <<'LOGSTUB'
#!/bin/sh
cat <<'OUT'
2026-12-10 00:05:01.100 E  openQ4-client_arm64[1234:56] (IOGPU) IOGPUMetalError: command buffer fault
2026-12-10 00:05:02.200 E  SecretOtherApp[9999:10] (IOGPU) IOGPUMetalError: other app fault
2026-12-10 00:05:03.300 E  kernel[0:1] (AGXAccelerator) GPU fault in openQ4
OUT
LOGSTUB
chmod +x "$cl_unified"

rm -f "$box/forbidden-tools.calls"
cl_zip=$(PATH="$RUNTIME_PATH" Q4M_WORK="$cl_work" Q4M_HOME="$cl_home" Q4M_LOGS="$cl_logs" \
  Q4M_APP="$cl_app" Q4M_DIAG_DIR="$cl_diag" Q4M_COLLECT_SKIP_SYS=1 \
  Q4M_COLLECT_USER="aliceplayer" Q4M_COLLECT_FULLNAME="Alice Quake" Q4M_COLLECT_HOSTNAME="alices-studio" \
  Q4M_SCREEN_LIMIT="120 8.3 16.7" Q4M_COLLECT_UNIFIED_LOG="$cl_unified" \
  "$here/q4-metal.zsh" collect-logs "$cl_dest")
ok "collect-logs writes zip to dest_dir and prints path on stdout (zero python3/perl/shasum)" eval '
  [[ -f "$cl_zip" && "${cl_zip:h}" == "$cl_dest" && "${cl_zip:t}" == Quake-4-Native-logs-*.zip ]]'
ok "collect-logs invoked zero python3, perl, or shasum" eval '[[ ! -s "$box/forbidden-tools.calls" ]]'

cl_unz="$cl_box/unzipped"
mkdir -p "$cl_unz"
unzip -q "$cl_zip" -d "$cl_unz"
cl_root=("$cl_unz"/Quake-4-Native-logs-*(N/[1]))
cl_dir="$cl_root[1]"
ok "collect-logs zip contains expected logs, metadata, reports, and left-out.txt" eval '
  [[ -f "$cl_dir/logs/q4-metal.log" && -f "$cl_dir/logs/q4-metal.log.1" && -f "$cl_dir/logs/q4-metal.log.2" &&
     -f "$cl_dir/logs/q4-flip-trace.log" && -f "$cl_dir/logs/q4-flip-trace.log.1" && -f "$cl_dir/logs/qconsole.log" &&
     -f "$cl_dir/prefs.conf" && -f "$cl_dir/source.conf" && -f "$cl_dir/VERSION" &&
     -f "$cl_dir/session-report.txt" && -f "$cl_dir/game-graphics-settings.txt" &&
     -f "$cl_dir/system-info.txt" && -f "$cl_dir/gpu-errors.txt" && -f "$cl_dir/left-out.txt" ]]'

ok "session-report.txt summarizes q4mtl init, warmup, stats windows, GPU/flip ms, VRAM peak, and shutdown" eval '
  grep -qF "Init (1): device=\"Apple M5 Max\" mode=layer size=3840x2160 samples=4 depth=memoryless ring=64MB" "$cl_dir/session-report.txt" &&
  grep -qF "Pipeline warmup (1): built=24 cached=12" "$cl_dir/session-report.txt" &&
  grep -qF "Stats windows: 2 (frames=2000, shown=1998, dropped=3, late=5, draws=31000)" "$cl_dir/session-report.txt" &&
  grep -qF "GPU ms: avg=1.30 (max_window=1.40) p99_max=2.00 worst=2.40" "$cl_dir/session-report.txt" &&
  grep -qF "Flip ms: p50_avg=0.90 (p50_max=0.95) p99_max=1.55" "$cl_dir/session-report.txt" &&
  grep -qF "VRAM peak: 242.25 MB (254017536 bytes)" "$cl_dir/session-report.txt" &&
  grep -qF "Shutdown (1): frames=2000 pso_after_frame1=0 prog_skip=0 restarts=1 presenter_threads=0" "$cl_dir/session-report.txt"'

ok "game-graphics-settings.txt keeps allowlisted Q4 cvars and omits binds, chat, ui_name, cdkey, IPs, paths, and secrets" eval '
  grep -qF "[baseoq4/openQ4Config.cfg]" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "[q4base/Quake4Config.cfg]" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_mode = -2" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_multiSamples = 4" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_skipAmbient = 0" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "image_anisotropy = 16" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_maxfps = 240" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "com_preciseTic = 1" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "in_mouse = 1" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "g_fov = 105" "$cl_dir/game-graphics-settings.txt" &&
  grep -qF "r_swapInterval = 0" "$cl_dir/game-graphics-settings.txt" &&
  ! grep -qiE "bind|callout|CfgPassword|CfgRcon|CDKEY|198\.51\.100|203\.0\.113|aliceplayer|SecretClan|StroggHunter|ImportedNick|r_badpath|r_badip" "$cl_dir/game-graphics-settings.txt"'

ok "system-info.txt reports Q4M_SCREEN_LIMIT, app version, prefs, crashes, and GPU error summary" eval '
  grep -qF "App Info.plist: version 1.0.0 (1.0.0)" "$cl_dir/system-info.txt" &&
  grep -qF "Prefs: metal_hud=1, fps=240, skip_launcher=0, debug_logging=1" "$cl_dir/system-info.txt" &&
  grep -qF "Display limit now (macOS, the main screen): 120 fps, refresh interval 8.3-16.7 ms" "$cl_dir/system-info.txt" &&
  grep -qF "IOGPUMetalError: 1 in Quake 4 Native, 1 in other apps" "$cl_dir/system-info.txt"'

ok "gpu-errors.txt counts other apps without naming them" eval '
  grep -qF "IOGPUMetalError: 1 in Quake 4 Native, 1 in other apps" "$cl_dir/gpu-errors.txt" &&
  ! grep -qF "SecretOtherApp" "$cl_dir/gpu-errors.txt"'

ok "crash-reports collects only recent Q4 Native reports, redacts host in filename, and excludes leaked/foreign/old reports" eval '
  [[ -f "$cl_dir/crash-reports/openQ4-client_arm64-2026-12-10-001000.ips" &&
     -f "$cl_dir/crash-reports/FirstStart_2026-12-10_HOST.spin" &&
     ! -e "$cl_dir/crash-reports/FirstStart-other-app.ips" &&
     ! -e "$cl_dir/crash-reports/Safari-2026-12-10.ips" &&
     ! -e "$cl_dir/crash-reports/openQ4-client_arm64-old.ips" &&
     ! -e "$cl_dir/crash-reports/openQ4-client_arm64-leaked.ips" ]] &&
  grep -qF "crash-reports/openQ4-client_arm64-leaked.ips" "$cl_dir/left-out.txt"'

ok "redaction replaced private values with markers while preserving loopback, warnings, and version strings" eval '
  grep -qF "~/Quake 4 Native.app" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "/Users/USER/game" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "NAME" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "HOST" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "PLAYER entered the game" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "PLAYER connected" "$cl_dir/logs/qconsole.log" &&
  grep -qF "^3WARNING: shader missing" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "steam=STEAMID" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "email=EMAIL" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "ipv6=[IP]:28004 IPv6:IP ip:IP" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "loopback=127.0.0.1 version=v1.2.3.4" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "password=REDACTED" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "net_serverRemoteConsolePassword \"REDACTED\"" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "cdkey \"REDACTED\"" "$cl_dir/logs/q4-metal.log" &&
  grep -qF "token: \"REDACTED\"" "$cl_dir/logs/q4-metal.log"'

ok "zero private values, chat lines, or player names leak anywhere in collected zip" eval '
  ! grep -riF -e "$HOME" -e "aliceplayer" -e "Alice Quake" -e "alices-studio" -e "$fake_steam64" \
    -e "StroggHunter" -e "ImportedNick" -e "strogg#1234" -e "team chat secret" -e "private lobby chat" -e "drop mega" -e "console chat secret" -e "drop quad" \
    -e "203.0.113.42" -e "198.51.100.7" -e "2001:db8::42" -e "2001:db8::99" -e "fe80::7" -e "alice@example.org" \
    -e "SuperSecret1" -e "RconSecret2" -e "TokSecret3" -e "ABCD-1234-EFGH-5678" -e "C02XYZ123456" -e "eyJ1234567890" "$cl_dir"'

cl_skip_zip=$(PATH="$RUNTIME_PATH" Q4M_WORK="$cl_work" Q4M_HOME="$cl_home" Q4M_LOGS="$cl_logs" \
  Q4M_APP="$cl_app" Q4M_DIAG_DIR="$cl_box/no-diag" Q4M_COLLECT_SKIP_SYS=1 \
  "$here/q4-metal.zsh" collect-logs "$cl_box/skip-out")
cl_skip_unz="$cl_box/skip-unz"
mkdir -p "$cl_skip_unz"
unzip -q "$cl_skip_zip" -d "$cl_skip_unz"
cl_skip_dir=("$cl_skip_unz"/Quake-4-Native-logs-*(N/[1]))
ok "collect-logs skips unified log cleanly when Q4M_COLLECT_SKIP_SYS=1" grep -qF "skipped" "$cl_skip_dir[1]/gpu-errors.txt"

print -r -- "not-a-dir" >"$cl_box/blocked-dest"
cl_fb_zip=$(PATH="$RUNTIME_PATH" Q4M_WORK="$cl_work" Q4M_HOME="$cl_home" Q4M_LOGS="$cl_logs" \
  Q4M_APP="$cl_app" Q4M_DIAG_DIR="$cl_box/no-diag" Q4M_COLLECT_SKIP_SYS=1 \
  "$here/q4-metal.zsh" collect-logs "$cl_box/blocked-dest")
ok "collect-logs falls back to Q4M_LOGS when destination is not writable" eval '
  [[ -f "$cl_fb_zip" && "${cl_fb_zip:h}" == "$cl_logs" ]]'
}

test_collect_limits() {
cl_big_logs="$cl_box/big-logs"
mkdir -p "$cl_big_logs"
{
  print -r -- "=== BIG_HEADER_SENTINEL"
  yes "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef" | head -n 90000 || true
  print -r -- "=== BIG_TAIL_SENTINEL"
} >"$cl_big_logs/q4-metal.log"
cl_big_zip=$(PATH="$RUNTIME_PATH" Q4M_WORK="$cl_work" Q4M_HOME="$cl_home" Q4M_LOGS="$cl_big_logs" \
  Q4M_APP="$cl_app" Q4M_DIAG_DIR="$cl_box/no-diag" Q4M_COLLECT_SKIP_SYS=1 \
  "$here/q4-metal.zsh" collect-logs "$cl_box/big-out")
cl_big_unz="$cl_box/big-unz"
mkdir -p "$cl_big_unz"
unzip -q "$cl_big_zip" -d "$cl_big_unz"
cl_big_dir=("$cl_big_unz"/Quake-4-Native-logs-*(N/[1]))
ok "collect-logs trims >5MB q4-metal.log while preserving header and tail" eval '
  grep -qF "BIG_HEADER_SENTINEL" "$cl_big_dir[1]/logs/q4-metal.log" &&
  grep -qF "trimmed to header + last 5 MB" "$cl_big_dir[1]/logs/q4-metal.log" &&
  grep -qF "BIG_TAIL_SENTINEL" "$cl_big_dir[1]/logs/q4-metal.log" &&
  (( $(wc -c <"$cl_big_dir[1]/logs/q4-metal.log") < 5100000 ))'

lk_dir="$cl_box/leak-unit"
mkdir -p "$lk_dir"
: >"$lk_dir/empty"
print -r -- "StroggHunter" >"$lk_dir/plong"
ok "q4m_collect_leak_check fails closed on unredacted IPv6, Steam3, space-form secrets, cdkey, player names, and chat" eval '
  zsh -c '\''
    set -euo pipefail
    eval "$(sed -n "/^q4m_collect_leak_check()/,/^}/p" "'"$here"'/q4-metal.zsh")"
    d="'"$lk_dir"'"
    for s in "IPv6:2001:db8::42" "[U:1:987654]" "seta net_serverRemoteConsolePassword SecretPass" "seta cdkey ABCD-1234" "aa:bb:cc:dd:ee:ff" "StroggHunter entered"; do
      print -r -- "$s" >"$d/case.txt"
      if q4m_collect_leak_check "$d/case.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" 0; then exit 1; fi
    done
    print -r -- "^c900Other^0: leaked chat" >"$d/chat.txt"
    if q4m_collect_leak_check "$d/chat.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/empty" "$d/empty" 1; then exit 1; fi
    print -r -- "IPv6:IP [U:1:STEAMID] seta net_serverRemoteConsolePassword REDACTED seta cdkey REDACTED MAC-ADDRESS PLAYER entered" >"$d/clean.txt"
    q4m_collect_leak_check "$d/clean.txt" "$d/empty" "$d/empty" "$d/empty" "" "$d/plong" "$d/empty" 1
  '\'''
}

test_paravirtual_ci_gpu() (
  set -euo pipefail
  eval "$(sed -n '/^q4m_probe_field()/,/^}/p;/^q4m_is_paravirtual_ci_gpu()/,/^}/p' "$here/q4-metal.zsh")"
  local real_m5 broken_real ci_paravirt ci_no_gpu ci_vm_metal3 ci_unknown_vm
  real_m5=$'hv_vmm=0\ndevice=Apple M5 Max\nhas_device=1\nis_paravirtual=0\napple7=1\nmetal3=1\nbc=1\nmetal3_ready=1'
  broken_real=$'hv_vmm=0\ndevice=nil\nhas_device=0\nis_paravirtual=0\napple7=0\nmetal3=0\nbc=0\nmetal3_ready=0'
  ci_paravirt=$'hv_vmm=1\ndevice=Apple Paravirtual device\nhas_device=1\nis_paravirtual=1\napple7=0\nmetal3=0\nbc=1\nmetal3_ready=0'
  ci_no_gpu=$'hv_vmm=1\ndevice=nil\nhas_device=0\nis_paravirtual=0\napple7=0\nmetal3=0\nbc=0\nmetal3_ready=0'
  ci_vm_metal3=$'hv_vmm=1\ndevice=Apple Paravirtual device\nhas_device=1\nis_paravirtual=1\napple7=1\nmetal3=1\nbc=1\nmetal3_ready=1'
  ci_unknown_vm=$'hv_vmm=1\ndevice=Custom GPU\nhas_device=1\nis_paravirtual=0\napple7=0\nmetal3=0\nbc=0\nmetal3_ready=0'
  q4m_is_paravirtual_ci_gpu "$ci_paravirt" true
  q4m_is_paravirtual_ci_gpu "$ci_no_gpu" true
  ! q4m_is_paravirtual_ci_gpu "$real_m5" true
  ! q4m_is_paravirtual_ci_gpu "$broken_real" true
  ! q4m_is_paravirtual_ci_gpu "$ci_paravirt" ""
  ! q4m_is_paravirtual_ci_gpu "$ci_vm_metal3" true
  ! q4m_is_paravirtual_ci_gpu "$ci_unknown_vm" true
)
test_mac_verify_guards() (
  set -euo pipefail
  eval "$(sed -n '/^q4m_check_mac_verify_guards()/,/^}/p' "$here/q4-metal.zsh")"
  local lock_file="$box/capture.lock"
  rm -f "$lock_file"
  export Q4M_MEDIA_LOCK="$lock_file"
  local clean_ps busy
  clean_ps=$'101 /bin/zsh -l\n202 /usr/bin/git status\n303 /System/Library/CoreServices/Finder.app/Contents/MacOS/Finder'
  q4m_check_mac_verify_guards "$clean_ps"
  for busy in \
    "401 /Applications/Quake 4 Native.app/Contents/MacOS/openQ4-client_arm64 +map q4dm1" \
    "402 /Applications/Quake 4 Native.app/Contents/MacOS/FirstStart" \
    "403 /usr/local/bin/q2pro +demo q2demo1" \
    "404 /opt/homebrew/bin/ffmpeg -f avfoundation -i 1 out.mp4" \
    "405 /usr/sbin/screencapture -v /tmp/clip.mov" \
    "406 /Applications/OBS.app/Contents/MacOS/OBS" \
    "407 /bin/zsh /Users/dev/onmac-io/media/scripts/capture.zsh"; do
    if q4m_check_mac_verify_guards "$busy" 2>/dev/null; then exit 1; fi
  done
  : >"$lock_file"
  if q4m_check_mac_verify_guards "$clean_ps" 2>/dev/null; then exit 1; fi
  Q4M_VERIFY_MAC_ALLOW_BUSY=1 q4m_check_mac_verify_guards "$clean_ps"
  rm -f "$lock_file"
)
test_guards() {
ok "q4m_is_paravirtual_ci_gpu classifies hosted VM paravirtual GPU and fails closed on real Apple Silicon" test_paravirtual_ci_gpu
ok "q4m_check_mac_verify_guards blocks running games, Media Creation tools, and capture locks" test_mac_verify_guards

if [[ "$(uname -s)" == Linux ]]; then
  ok "verify-mac fails closed on Linux" eval '! "$here/q4-metal.zsh" verify-mac --dry-run >/dev/null 2>&1'
fi
}

if (( platform_only )); then
  test_app
  seed_depot
  ok "use depot merges depot_2211 + depot_2213 into store" q use depot
  test_launch
  test_collect_logs
else
  test_maps
  rm -rf "$QL_WORK"
  test_prefs
  test_app
  test_depot
  test_launch
  test_import
  test_release_layout
  test_collect_logs
  test_collect_limits
  test_guards
fi

print -r -- "$checks checks, $failures failures"
(( failures == 0 ))
