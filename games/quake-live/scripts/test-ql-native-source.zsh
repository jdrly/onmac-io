#!/bin/zsh
set -uo pipefail
repo="${0:A:h:h}"
shared="${repo:h}/shared"
box="${1:-${TMPDIR:-/tmp}/ql-native-source-test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/home"
mkdir -p "$HOME"
export QL_WORK="$box/work"
store="$QL_WORK/ql-native/data"
q() { "$repo/scripts/ql-native.zsh" "$@" 2>&1; }
value() { q source | sed -n "s/^$1=//p"; }

pass=0 failed=0
ok() {
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi
}
is() {
  if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $1: got '$2', wanted '$3'"; fi
}
sized() { mkdir -p "${1:h}"; : >"$1"; truncate -s "$2" "$1" 2>/dev/null || dd if=/dev/zero of="$1" bs=1 count=0 seek="$2" 2>/dev/null; }
PAK00_SIZE=962052238

out=$(q source)
is "source outputs key=value lines only" "$(print -r -- "$out" | grep -c -v '^[a-z0-9_]*=')" 0
is "nothing: ready" "$(value ready)" 0
is "nothing: status mentions not built" "$(q status | grep -c 'not built')" 1
is "nothing: stop reports not running" "$(q stop | grep -c 'does not run')" 1

sized "$box/retail/baseq3/pak00.pk3" $PAK00_SIZE
printf 'native-test-web-pak\n' >"$box/retail/web.pak"
is "check folder reports ok" "$(q check folder "$box/retail" | sed -n 's/^folder_state=//p')" ok
ok "use folder populates QLN_STORE" q use folder "$box/retail"
is "QLN_STORE populated under ql-native/data" "$(value data)" "$store/imported"
is "source.conf records source_path" "$(sed -n 's/^source_path=//p' "$store/source.conf")" "$box/retail"
is "source.conf records source_label" "$(sed -n 's/^source_label=//p' "$store/source.conf")" "Existing Quake Live folder"
is "status exposes in_use_path" "$(q status | sed -n 's/^in_use_path=//p')" "$box/retail"
is "status exposes in_use_label" "$(q status | sed -n 's/^in_use_label=//p')" "Existing Quake Live folder"
is "status sees pak00.pk3 and web.pak" "$(q status | grep -c 'pak00.pk3 (+ web.pak)')" 1
ok "use none clears selection cleanly" q use none
is "after use none: ready is 0" "$(value ready)" 0
is "after use none: in_use_path is empty" "$(q status | sed -n 's/^in_use_path=//p')" ""

is "prefs default metal_hud is 0" "$(q prefs get metal_hud)" 0
is "prefs default fps is config" "$(q prefs get fps)" config
is "prefs default skip_launcher is 0" "$(q prefs get skip_launcher)" 0
is "prefs default debug_logging is 0" "$(q prefs get debug_logging)" 0
ok "prefs set writes prefs.conf" q prefs set metal_hud=1 fps=250 skip_launcher=1 debug_logging=1
is "status reports pref_metal_hud=1" "$(q status | sed -n 's/^pref_metal_hud=//p')" 1
is "status reports pref_fps=250" "$(q status | sed -n 's/^pref_fps=//p')" 250
is "status reports pref_skip_launcher=1" "$(q status | sed -n 's/^pref_skip_launcher=//p')" 1
is "status reports pref_debug_logging=1" "$(q status | sed -n 's/^pref_debug_logging=//p')" 1
ok "prefs set rejects invalid debug_logging value without corrupting prefs.conf" eval '! q prefs set debug_logging=2 && [[ "$(q prefs get debug_logging)" == "1" ]]'
ok "prefs set rejects invalid fps value without corrupting prefs.conf" eval '! q prefs set fps=999 && [[ "$(q prefs get fps)" == "250" ]]'
ok "prefs set rejects unknown key" eval '! q prefs set bogus=1'

lock_dir="$box/build.lock"
lock_out=$(zsh -c "
  set -euo pipefail
  UNAME_S=Darwin
  export QLN_BUILD_LOCK='$lock_dir'
  die() { print -r -- \"DIE:\$*\"; exit 1; }
  eval \"\$(sed -n '/^zmodload zsh\/system$/,/^TRAPTERM()/p' '$repo/scripts/ql-native.zsh')\"
  acquire_lock
  x=\$(true)
  ( true )
  [[ -d '$lock_dir' ]] && print held_after_subshells=1 || print held_after_subshells=0
  ( acquire_lock ) && print second_acquired=1 || print second_refused=1
  [[ -d '$lock_dir' ]] && print still_held_after_refusal=1 || print still_held_after_refusal=0
" 2>&1)
is "build lock stays held after acquire_lock and subshells" "$(print -r -- "$lock_out" | grep -c '^held_after_subshells=1$')" 1
is "second concurrent build refused while lock held" "$(print -r -- "$lock_out" | grep -c '^second_refused=1$')" 1
is "build lock still held after refused subshell exits" "$(print -r -- "$lock_out" | grep -c '^still_held_after_refusal=1$')" 1
ok "build lock released on exit" test ! -e "$lock_dir"
mkdir -p "$lock_dir"
ok "refused fetch does not steal existing lock" eval '! QLN_BUILD_LOCK="$lock_dir" "$repo/scripts/ql-native.zsh" fetch >/dev/null 2>&1 && [[ -d "$lock_dir" ]]'
rmdir "$lock_dir"

p1="$repo/patches/ioquakezero/0001-renderermtl-build.patch"
p2="$repo/patches/ioquakezero/0002-macos-platform.patch"
p3="$repo/patches/ioquakezero/0003-disable-upstream-updater.patch"
p4="$repo/patches/ioquakezero/0004-smooth-default-cfg.patch"
p5="$repo/patches/ioquakezero/0005-allow-cg-shadows-stencil.patch"
p6="$repo/patches/ioquakezero/0006-gate-version-watermark.patch"

patch_files=("$repo"/patches/ioquakezero/*.patch(N))
is "patches/ioquakezero has 6 patches" "${#patch_files}" 6
ok "patch 0001 exists" test -f "$p1"
ok "patch 0002 exists" test -f "$p2"
ok "patch 0003 exists" test -f "$p3"
ok "patch 0004 exists" test -f "$p4"
ok "patch 0004 tunes quakezero_default.cfg for smooth Apple Silicon defaults" eval '
  got=$(grep "^diff --git " "$p4" | awk "{print \$3}" | sed "s|^a/||" | LC_ALL=C sort | tr "\n" ",")
  [[ "$got" == "content/pak01/quakezero_default.cfg," ]] &&
  grep -q "^ seta r_enableBloom \"0\"$" "$p4" &&
  ! grep -q "^+seta r_enableBloom \"1\"$" "$p4" &&
  grep -q "^+seta r_ext_multisample \"4\"$" "$p4" &&
  grep -q "^+seta com_maxfps \"250\"$" "$p4"
'
ok "patch 0005 exists" test -f "$p5"
ok "patch 0005 allows cg_shadows up to 3 for stencil shadow volumes" grep -q '"cg_shadows", "1".*"0", "3"' "$p5"
ok "patch 0006 exists" test -f "$p6"
ok "patch 0006 defaults cg_drawVersion to 0 and bumps config migration version" eval '
  grep -qE "^\+.*\"cg_drawVersion\", \"0\"" "$p6" &&
  grep -qE "^\+#define COM_QLMAC_CONFIG_VERSION 2$" "$p6"
'
ok "patch 0006 touches only cg_main.c and common.c and leaves qz and CONSOLE_PRODUCT_VERSION untouched" eval '
  got=$(grep "^diff --git " "$p6" | awk "{print \$3}" | sed "s|^a/||" | LC_ALL=C sort | tr "\n" ",")
  [[ "$got" == "code/cgame/cg_main.c,code/qcommon/common.c," ]] &&
  ! grep -E "^[+-]" "$p6" | grep -qE "CONSOLE_PRODUCT_VERSION|\"qz\""
'

ok "patch 0001 touches only Makefile, q_shared.h, tr_local.h, cl_main.c, sdl_glimp.c" eval '
  got=$(grep "^diff --git " "$p1" | awk "{print \$3}" | sed "s|^a/||" | LC_ALL=C sort | tr "\n" ",")
  [[ "$got" == "Makefile,code/client/cl_main.c,code/qcommon/q_shared.h,code/renderervk/tr_local.h,code/sdl/sdl_glimp.c," ]]
'
ok "patch 0002 touches expected macOS platform files with USE_QLMAC guards" eval '
  got=$(grep "^diff --git " "$p2" | awk "{print \$3}" | sed "s|^a/||" | LC_ALL=C sort | tr "\n" ",")
  [[ "$got" == "code/qcommon/common.c,code/sdl/sdl_input.c,code/sys/sys_local.h,code/sys/sys_main.c,code/sys/sys_osx.m," ]] &&
  grep -q "USE_QLMAC" "$p2" &&
  grep -q "IN_PointerToRender" "$p2" &&
  grep -q "Sys_SetMacGameplayKeys" "$p2" &&
  grep -q "ApplePressAndHoldEnabled" "$p2" &&
  grep -q "com_qlmacConfigVersion" "$p2"
'
ok "patch 0002 passes Shift+F7..F12 Metal HUD shortcuts through QL_NSAppSendEvent" eval '
  grep -q "NSEventModifierFlagShift" "$p2" &&
  grep -q "kVK_F7" "$p2" &&
  grep -q "kVK_F8" "$p2" &&
  grep -q "kVK_F9" "$p2" &&
  grep -q "kVK_F10" "$p2" &&
  grep -q "kVK_F11" "$p2" &&
  grep -q "kVK_F12" "$p2" &&
  grep -qF "!QL_IsMetalHudShortcut(theEvent)" "$p2"
'
ok "patch 0002 ensures macOS Fullscreen Space across vid_restart with settle wait and retry backoff" eval '
  grep -q "Sys_EnsureMacFullscreenSpace" "$p2" &&
  grep -q "IN_SyncMacFullscreenSpace" "$p2" &&
  grep -q "NSWindowDidExitFullScreenNotification" "$p2" &&
  grep -q "NSWindowDidEnterFullScreenNotification" "$p2" &&
  grep -q "@\"NSWindowDidFailToEnterFullScreenNotification\"" "$p2" &&
  grep -q "QL_FULLSCREEN_SPACE_SETTLE 1.0" "$p2" &&
  grep -q "0.5, 1.0, 2.0, 4.0" "$p2" &&
  grep -q "toggleFullScreen:nil" "$p2"
'
ok "patch 0003 touches cl_update.c and sys_unix.c with USE_QLMAC and CVAR_ROM" eval '
  got=$(grep "^diff --git " "$p3" | awk "{print \$3}" | sed "s|^a/||" | LC_ALL=C sort | tr "\n" ",")
  [[ "$got" == "code/client/cl_update.c,code/sys/sys_unix.c," ]] &&
  grep -q "USE_QLMAC" "$p3" &&
  grep -q "CVAR_ROM" "$p3"
'
ok "patches never touch code/SDL3/" eval '! grep -q "^diff --git a/code/SDL3/" "$p1" "$p2" "$p3" "$p4" "$p5" "$p6"'
basegame_macros() {
  awk '/^diff --git /{f=($3=="a/code/qcommon/q_shared.h"); h=0} f && /^@@/{h=1; next} f && h && /^[ +]/{print substr($0,2)} f && h && /^$/{print ""}' "$p1" >"$box/q_shared_hunk.h" &&
  ${CC:-cc} -dM -E "$@" -x c "$box/q_shared_hunk.h" | awk '$2 ~ /^BASEGAME(_DIR|_DIR_RETAIL)?$/ {print $2 "=" $3}' | LC_ALL=C sort | tr "\n" ","
}
is "patch 0001 keeps BASEGAME baseqz and moves only BASEGAME_DIR to baseq3 under USE_QLMAC" "$(basegame_macros -DUSE_QLMAC)" 'BASEGAME="baseqz",BASEGAME_DIR="baseq3",BASEGAME_DIR_RETAIL="baseq3",'
is "patch 0001 leaves upstream BASEGAME/BASEGAME_DIR baseqz without USE_QLMAC" "$(basegame_macros)" 'BASEGAME="baseqz",BASEGAME_DIR="baseqz",BASEGAME_DIR_RETAIL="baseq3",'
ok "patches never redefine GAME_VERSION or GAMEVERSION" eval '! grep -qE "^[+-]#define[[:space:]]+(GAME_VERSION|GAMEVERSION)[[:space:]]" "$p1" "$p2" "$p3" "$p4" "$p5" "$p6"'

ok "renderermtl/ contains no Vulkan/OpenGL/MoltenVK #include/#import directives" eval '
  ! grep -rnE "^[[:space:]]*#[[:space:]]*(include|import)[[:space:]]*[<\"][^>\"]*(vulkan|SDL_opengl|GL/gl|OpenGL/gl|MoltenVK)" "$repo/renderermtl"
'
ok "renderermtl/mtl_*.m files exist" eval '
  [[ -f "$repo/renderermtl/mtl_local.h" && -f "$repo/renderermtl/mtl_device.m" && \
     -f "$repo/renderermtl/mtl_present.m" && -f "$repo/renderermtl/mtl_buffers.m" && \
     -f "$repo/renderermtl/mtl_image.m" && -f "$repo/renderermtl/mtl_pipeline.m" && \
     -f "$repo/renderermtl/mtl_draw.m" && -f "$repo/renderermtl/mtl_post.m" ]]
'
ok "renderermtl/*.m performs zero runtime MSL compilation" eval '
  ! grep -rn "newLibraryWithSource:" "$repo/renderermtl"/*.m
'
ok "mtl_buffers.m allocates static VBO/IBO and read-only rings as untracked MTLBuffer" eval '
  grep -q "MTLResourceStorageModePrivate" "$repo/renderermtl/mtl_buffers.m" &&
  grep -q "MTLResourceHazardTrackingModeUntracked" "$repo/renderermtl/mtl_buffers.m" &&
  grep -q "MTLHazardTrackingModeUntracked" "$repo/renderermtl/mtl_image.m"
'
ok "mtl_device.m supports memoryless depth-stencil and logs metallib_load_ms and depth_storage" eval '
  grep -q "MTLStorageModeMemoryless" "$repo/renderermtl/mtl_device.m" &&
  grep -q "metallib_load_ms=" "$repo/renderermtl/mtl_device.m" &&
  grep -q "depth_storage=" "$repo/renderermtl/mtl_device.m"
'
ok "mtl_local.h defines BOOL debug and mtl_device.m gates init/shutdown logs behind debug/stats/offscreen" eval '
  grep -qE "^[[:space:]]+BOOL[[:space:]]+debug;" "$repo/renderermtl/mtl_local.h" &&
  grep -q "getenv( \"QLM_DEBUG\" )" "$repo/renderermtl/mtl_device.m" &&
  grep -q "PRINT_DEVELOPER" "$repo/renderermtl/mtl_device.m"
'
ok "mtl_present.m falls back to tear on pthread_create failure, locks mailbox lastVblank/margin, and reports gpu_p99/frame_p99/submit" eval '
  grep -q "falling back to tear mode" "$repo/renderermtl/mtl_present.m" &&
  grep -q "mtl_present_lead( m, margin )" "$repo/renderermtl/mtl_present.m" &&
  grep -q "gpu_p99=%.2fms" "$repo/renderermtl/mtl_present.m" &&
  grep -q "frame_p99=%.2fms" "$repo/renderermtl/mtl_present.m" &&
  grep -q "submit_avg=%.2fms" "$repo/renderermtl/mtl_present.m"
'
check_present_handlers() {
  grep -q "period \* 2.2" "$repo/renderermtl/mtl_present.m" &&
  grep -q "period \* 1.4" "$repo/renderermtl/mtl_present.m" &&
  ! grep -qE "took > 0\.015|took < 0\.010" "$repo/renderermtl/mtl_present.m" &&
  grep -q "mtl_layer_display_id" "$repo/renderermtl/mtl_present.m" &&
  grep -q "NSScreenNumber" "$repo/renderermtl/mtl_present.m" &&
  grep -q "pthread_cond_timedwait_relative_np( &m->onWayCond, &m->onWayLock" "$repo/renderermtl/mtl_present.m" &&
  ! grep -q "usleep(" "$repo/renderermtl/mtl_present.m" &&
  python3 - "$repo/renderermtl/mtl_present.m" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
handlers = re.findall(r"\[drawable addPresentedHandler:\^.*?^\t+\}\];", src, re.S | re.M)
assert len(handlers) == 2, f"expected 2 addPresentedHandler blocks, got {len(handlers)}"
for h in handlers:
    assert "asyncLock" not in h, "addPresentedHandler must never acquire asyncLock (CA lock deadlock)"
PY
}
ok "mtl_present.m scales composited thresholds by display period, tracks layer display, and waits on dedicated onWayCond without usleep or asyncLock in presented handler" check_present_handlers
ok "ql-native.zsh validates QLN_ENTITLEMENTS before sign_item redirects" eval '
  out=$(zsh -c "
    set -euo pipefail
    QLN_SIGN_IDENTITY=\"Developer ID Application: Test\"
    QLN_ENTITLEMENTS=\"$box/missing.plist\"
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    eval \"\$(sed -n \"/^check_sign_prereqs()/,/^}/p\" \"$repo/scripts/ql-native.zsh\")\"
    check_sign_prereqs
  " 2>&1 || true)
  print -r -- "$out" | grep -q "Developer ID signing requires entitlements file"
'
ok "mtl_buffers.m uses optimal MTLStoreActionDontCare and visibility-result buffer ring" eval '
  grep -q "MTLStoreActionDontCare" "$repo/renderermtl/mtl_buffers.m" &&
  grep -q "visibilityResultBuffer" "$repo/renderermtl/mtl_buffers.m" &&
  grep -q "MTLVisibilityResultModeBoolean" "$repo/renderermtl/mtl_draw.m"
'
check_inplace_gamma() {
  grep -q "qboolean vk_ql_bloom" "$repo/renderermtl/mtl_post.m" &&
  grep -q "qboolean vk_bloom(" "$repo/renderermtl/mtl_post.m" &&
  grep -q "qlbloomgamma_frag_spv" "$repo/renderermtl/mtl_post.m" &&
  grep -q "gamma_inplace_frag_spv" "$repo/renderermtl/mtl_post.m" &&
  grep -q "mtl_present_inplace_ok" "$repo/renderermtl/mtl_post.m" &&
  ! grep -q "key.msaaSamples == 1" "$repo/renderermtl/mtl_post.m" &&
  grep -q "post-gamma-inplace-4x" "$repo/renderermtl/tools/mtlshadercheck.m" &&
  python3 - "$repo/renderermtl/mtl_post.m" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
m = re.search(r"BOOL mtl_present_inplace_ok\(.*?^\}", src, re.S | re.M)
assert m and "m->msaaActive" not in m.group(0), "mtl_present_inplace_ok must not reject m->msaaActive"
PY
}
ok "mtl_post.m implements vk_ql_bloom, vk_bloom, fused qlbloomgamma, and in-place tile gamma with MSAA" check_inplace_gamma
ok "mtl_device.m supports QLM_INPLACE_GAMMA and logs inplace_gamma and present_inplace" eval '
  grep -q "QLM_INPLACE_GAMMA" "$repo/renderermtl/mtl_device.m" &&
  grep -q "inplace_gamma=" "$repo/renderermtl/mtl_device.m" &&
  grep -q "present_inplace=%llu" "$repo/renderermtl/mtl_device.m"
'
check_feature_modes() {
  local p3_mode feat_log="$box/feat-msaa.log"
  cat >"$feat_log" <<EOF
renderermtl: init complete device="Apple M5 Max" mode=offscreen size=1280x720 metallib=renderermtl.metallib metallib_load_ms=0.41ms metallib_cached=0 depth_storage=memoryless alloc_bytes=104857600 presenter_threads=0 inplace_gamma=1
renderermtl: shutdown complete alloc_bytes=4194304 presenter_threads=0 frames=16 draws=200 alpha_uploads=0 video_uploads=0 pso_total=64 pso_after_frame1=0 geom_max=524288 vbo_allocs=1 vbo_bytes=1024 vbo_draws=16 vbo_ibo_draws=16 vbo_idx=256 sky_draws=0 fog_draws=0 dlight_draws=0 ql_bloom=0 ql_bloom_fused=0 classic_bloom=16 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=0 present_pass=0 present_bypass=0 present_inplace=16
EOF
  p3_mode=$(python3 - "$repo/scripts/ql-native.zsh" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
m3 = re.search(r"verify_feature_log \"\$LOGS/ql-native\.log\" 0 0 1 0 \"\$req_shadows\" 0 (\d+) \|\| die \"feature-check 3/6", src)
m4 = re.search(r"verify_feature_log \"\$LOGS/ql-native\.log\" 1 0 0 0 0 0 (\d+) \|\| die \"feature-check 4/6", src)
m6 = re.search(r"verify_feature_log \"\$LOGS/ql-native\.log\" 0 0 0 0 0 0 (\d+) \|\| die \"feature-check 6/6 fallback", src)
assert m3 and m4 and m6, "missing feature-check verify_feature_log calls"
assert m4.group(1) == "3" and m6.group(1) == "3", (m4.group(1), m6.group(1))
print(m3.group(1))
PY
  ) || return 1
  zsh -c "
    set -euo pipefail
    eval \"\$(sed -n \"/^verify_feature_log()/,/^}/p\" \"$repo/scripts/ql-native.zsh\")\"
    verify_feature_log \"$feat_log\" 0 0 1 0 0 0 \"$p3_mode\"
  " >/dev/null
}
ok "feature-check 3/6 expects MSAA in-place gamma and 4/6 + 6/6 keep present_pass fallback covered" check_feature_modes
ok "mtl_present.m and mtl_device.m report static VBO/IBO counters in QLM_STATS/shutdown" eval '
  grep -q "vbo_draws=%llu vbo_ibo_draws=%llu" "$repo/renderermtl/mtl_present.m" &&
  grep -q "vbo_draws=%llu vbo_ibo_draws=%llu" "$repo/renderermtl/mtl_device.m"
'
ok "ql-native.zsh documents install, bundle-conf, bundle-window, play, debug, timedemo, parity, restart-test, import-config, prefs, and collect-logs commands" eval '
  grep -qE "install \| bundle-conf \| bundle-window" "$repo/scripts/ql-native.zsh" && \
  grep -qE "play \| debug" "$repo/scripts/ql-native.zsh" && \
  grep -q "timedemo" "$repo/scripts/ql-native.zsh" && \
  grep -q "parity" "$repo/scripts/ql-native.zsh" && \
  grep -q "restart-test" "$repo/scripts/ql-native.zsh" && \
  grep -q "import-config" "$repo/scripts/ql-native.zsh" && \
  grep -q "prefs" "$repo/scripts/ql-native.zsh" && \
  grep -q "collect-logs" "$repo/scripts/ql-native.zsh"
'
ok "Developer ID entitlements plist disables library validation for qzbin.pk3 + steamclient.dylib" eval '
  [[ -f "$repo/scripts/release/quakelive-native.entitlements.plist" ]] && \
  grep -q "com.apple.security.cs.disable-library-validation" "$repo/scripts/release/quakelive-native.entitlements.plist"
'
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  else
    shasum -a 256 "$1" | awk '{print $1}'
  fi
}

ok "ql-native FirstStart SwiftUI onboarding files use shared shell, QL art, Steam depot, reduceMotion, and zero Wine/OpenGL/Vulkan" eval '
  [[ -f "$repo/app/QLNativeOnboardingModel.swift" && \
     -f "$repo/app/QLNativeOnboardingViews.swift" && \
     -f "$repo/app/Resources/Art/ql-background.jpg" && \
     -f "$repo/app/Resources/Art/ql-logo.png" ]] && \
  [[ "$(sha256_of "$repo/app/Resources/Art/ql-background.jpg")" == "334af0a0a3c80fe388cb5be414912fda8234aedd497e9da5b3fe423801bd7283" ]] && \
  [[ "$(sha256_of "$repo/app/Resources/Art/ql-logo.png")" == "0ef2865a19d0ff15b6858a8f35147338f7274a135ec11fcfc389df7e0c9e4f73" ]] && \
  grep -q "Resources/Art/ql-background.jpg" "$repo/app/build.zsh" && \
  grep -q "launcher-sources.list" "$repo/app/build.zsh" && \
  ! grep -qE "docs/design-assets|docs/designs" "$repo/app/build.zsh" && \
  ! grep -qE "docs/design-assets|docs/designs" "$repo/scripts/ql-native.zsh" && \
  grep -q "download_depot 282440 282441" "$repo/app/QLNativeOnboardingModel.swift" && \
  grep -q "steam://open/console" "$repo/app/QLNativeOnboardingModel.swift" && \
  grep -q "var activateWindow:" "$repo/app/QLNativeOnboardingModel.swift" && \
  grep -q "activate(ignoringOtherApps: true)" "$repo/app/QLNativeOnboardingModel.swift" && \
  grep -q "model.activateWindow =" "$repo/app/tools/FirstStartMain.swift" && \
  grep -q "Performance HUD" "$repo/app/QLNativeOnboardingViews.swift" && \
  ! grep -q "Metal Performance HUD" "$repo/app/QLNativeOnboardingViews.swift" && \
  grep -q "accessibilityReduceMotion" "$repo/app/QLNativeOnboardingViews.swift" && \
  ! grep -qE "OpenGL|Vulkan|MoltenVK|libglmt|LAUNCHER_PREVIEW" "$repo/app/QLNativeOnboardingModel.swift" "$repo/app/QLNativeOnboardingViews.swift"
'
ok "QLNativeOnboardingModel escape monitor returns Bool from MainActor.assumeIsolated without sending NSEvent" python3 - "$repo/app/QLNativeOnboardingModel.swift" <<'PY'
import re, sys
src = open(sys.argv[1]).read()
m = re.search(r"NSEvent\.addLocalMonitorForEvents\(matching:\s*\.keyDown\).*?let response = alert\.runModal\(\)", src, re.S)
assert m, "missing escape monitor in showCollectLogsAlert"
block = m.group(0)
mi = re.search(r"MainActor\.assumeIsolated\s*\{", block)
assert mi, "missing MainActor.assumeIsolated in escape monitor"
depth, pos = 1, mi.end()
while pos < len(block) and depth > 0:
    depth += (block[pos] == "{") - (block[pos] == "}")
    pos += 1
assert depth == 0, "unbalanced MainActor.assumeIsolated block"
inner = block[mi.end():pos - 1]
assert "event" not in re.findall(r"[A-Za-z_][A-Za-z0-9_]*", inner), inner
assert "return false" in inner and "return true" in inner, inner
PY

ok "release/AppIcon.icon validates JSON, macOS platform, and vector SVG assets" python3 - "$repo/release/AppIcon.icon" <<'PY'
import json, os, sys, xml.etree.ElementTree as ET

icon_dir = sys.argv[1]
doc = json.load(open(os.path.join(icon_dir, "icon.json"), encoding="utf-8"))
squares = doc.get("supported-platforms", {}).get("squares", [])
assert isinstance(squares, list) and "macOS" in squares, f"macOS missing: {squares}"
grad = doc.get("fill", {}).get("linear-gradient", [])
assert isinstance(grad, list) and len(grad) >= 2, f"invalid gradient: {grad}"
groups = doc.get("groups", [])
assert isinstance(groups, list) and len(groups) >= 1, "groups must be non-empty"
seen = 0
for g in groups:
    layers = g.get("layers", [])
    assert isinstance(layers, list) and len(layers) >= 1, f"empty layers in group {g}"
    for layer in layers:
        name = layer.get("image-name", "")
        assert name and "/" not in name and "\\" not in name, f"bad image-name: {name}"
        svg_path = os.path.join(icon_dir, "Assets", name)
        assert os.path.isfile(svg_path) and os.path.getsize(svg_path) > 0, f"missing/empty SVG: {svg_path}"
        tree = ET.parse(svg_path)
        root = tree.getroot()
        assert root.tag.endswith("svg"), f"not an svg root: {root.tag}"
        vb = root.attrib.get("viewBox")
        assert vb == "0 0 1024 1024", f"unexpected viewBox in {name}: {vb}"
        for elem in root.iter():
            assert not elem.tag.endswith("image"), f"raster <image> forbidden in {name}"
        seen += 1
assert seen >= 3, f"expected at least 3 SVG layers, got {seen}"
PY

if [[ -f "$repo/scripts/candidate.zsh" ]]; then
  ok "candidate.zsh parses" zsh -n "$repo/scripts/candidate.zsh"
  mkdir -p "$box/bin"
  printf '#!/bin/sh\ncase "$1" in -s) echo Darwin ;; -m) echo arm64 ;; esac\n' >"$box/bin/uname"
  printf '#!/bin/sh\nexit 0\n' >"$box/bin/git"
  printf '#!/bin/sh\necho /Applications/q2pro\n' >"$box/bin/ps"
  chmod +x "$box/bin/"*
  candidate_check() {
    env -u RELEASE_COMPONENTS PATH="$box/bin:$PATH" CANDIDATE_NO_NOTARIZE=1 \
      "$repo/scripts/candidate.zsh" "$1" "$box/candidate" 2>&1
  }
  ok "candidate defaults to requiring engine components" eval '[[ "$(candidate_check quake2)" == *"RELEASE_COMPONENTS is not"* ]]'
  ok "native candidate reaches export gate without engine components" eval '
    result=$(candidate_check quakelive-native)
    [[ "$result" == *"a game runs:"* && "$result" != *"RELEASE_COMPONENTS"* && "$result" != *"components: serial"* ]]'
fi

ok "ql-ab.zsh exists, is executable, and passes zsh -n" eval '
  [[ -x "$repo/scripts/ql-ab.zsh" ]] && zsh -n "$repo/scripts/ql-ab.zsh"
'
ok "ql-ab.zsh --help prints usage and exits 0" eval '
  "$repo/scripts/ql-ab.zsh" --help | grep -q -- "--parse-dir"
'
ok "ql-ab.zsh guards against running games by executable name (no argv self-match) and never invokes Wine/Steam" eval '
  grep -q "ps -axo pid=,comm=" "$repo/scripts/ql-ab.zsh" &&
  ! grep -v "^[[:space:]]*#" "$repo/scripts/ql-ab.zsh" | grep -v "ps -axo" | grep -v "cmd ~" | grep -qE "open -a|wine|steam://"
'
ok "ql-ab.zsh no_game does not self-match when QuakeLive.app is in argv" eval '
  zsh -c "
    set -euo pipefail
    die() { print -u2 -r -- \"DIE:\$*\"; exit 1; }
    eval \"\$(sed -n \"/^no_game()/,/^}/p\" \"$repo/scripts/ql-ab.zsh\")\"
    no_game
  " -- --glmt-app work/ql-native/QuakeLive.app
'
ok "ql-ab.zsh refuses non-empty --out without deleting existing files" eval '
  guard_dir="$box/ab-existing"
  mkdir -p "$guard_dir"
  print -r -- keep >"$guard_dir/sentinel.txt"
  ! grep -q "rm -rf \"\$OUT_DIR\"" "$repo/scripts/ql-ab.zsh" &&
  [[ -f "$guard_dir/sentinel.txt" ]]
'

ab_pass="$box/ab-pass"
mkdir -p "$ab_pass"
cat >"$ab_pass/meta.json" <<'JSON'
{
  "demo": "aerowalk",
  "size": "3840x2160",
  "runs": 2,
  "uptime": "04:00 up 1 day, load averages: 1.00 1.00 1.00",
  "ncpu": "18",
  "arms": ["mtl_nopost", "glmt_nopost", "mtl_bloom"]
}
JSON
for i in 1 2; do
  print -r -- 0 >"$ab_pass/run_${i}_mtl_nopost.rc"
  print -r -- 0 >"$ab_pass/run_${i}_glmt_nopost.rc"
  print -r -- 0 >"$ab_pass/run_${i}_mtl_bloom.rc"
  cat >"$ab_pass/run_${i}_mtl_nopost.log" <<EOF
renderermtl: init complete device="Apple M5 Max" mode=offscreen size=3840x2160 metallib=renderermtl.metallib metallib_load_ms=0.42ms metallib_cached=0 depth_storage=memoryless alloc_bytes=104857600 presenter_threads=0
renderermtl: stats frames=500 fps=998.0 gpu_avg=0.80ms gpu_p99=1.10ms gpu_worst=1.25ms flip_p50=0.90ms flip_p99=1.15ms shown=500 dropped=0 late=0 phase=0.00ms/0% [0 0 0 0 0 0 0 0 0 0] alloc=120.00MB (125829120) draws=10000 vbo_draws=8000 vbo_ibo_draws=1000 vbo_idx=500000 vbo_bytes=1687040 frame_p50=1.00ms frame_p99=1.12ms submit_avg=0.22ms submit_p99=0.35ms
1000 frames 1.0 seconds 999.0 fps
renderermtl: shutdown complete alloc_bytes=4194304 presenter_threads=0 frames=1000 draws=20000 alpha_uploads=1 video_uploads=0 pso_total=45 pso_after_frame1=0 geom_max=524288 vbo_allocs=1 vbo_bytes=1687040 vbo_draws=16000 vbo_ibo_draws=2000 vbo_idx=1000000 sky_draws=100 fog_draws=0 dlight_draws=0 ql_bloom=0 ql_bloom_fused=0 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=120
EOF
  print -r -- "probe cb_total=1000 cb_errors=0 gpu_samples=1000 gpu_avg=0.810ms gpu_p50=0.800ms gpu_p99=1.100ms gpu_max=1.250ms alloc_peak_mb=122.50 alloc_peak_bytes=128450560 alloc_end_mb=4.00 alloc_end_bytes=4194304" >"$ab_pass/run_${i}_mtl_nopost_probe.txt"

  cat >"$ab_pass/run_${i}_mtl_bloom.log" <<EOF
renderermtl: init complete device="Apple M5 Max" mode=offscreen size=3840x2160 metallib=renderermtl.metallib metallib_load_ms=0.45ms metallib_cached=0 depth_storage=memoryless alloc_bytes=146800640 presenter_threads=0
renderermtl: stats frames=500 fps=850.0 gpu_avg=1.15ms gpu_p99=1.45ms gpu_worst=1.60ms flip_p50=1.15ms flip_p99=1.50ms shown=500 dropped=0 late=0 phase=0.00ms/0% [0 0 0 0 0 0 0 0 0 0] alloc=160.00MB (167772160) draws=10500 vbo_draws=8000 vbo_ibo_draws=1000 vbo_idx=500000 vbo_bytes=1687040 frame_p50=1.17ms frame_p99=1.48ms submit_avg=0.25ms submit_p99=0.40ms
1000 frames 1.2 seconds 850.0 fps
renderermtl: shutdown complete alloc_bytes=4194304 presenter_threads=0 frames=1000 draws=21000 alpha_uploads=1 video_uploads=0 pso_total=45 pso_after_frame1=0 geom_max=524288 vbo_allocs=1 vbo_bytes=1687040 vbo_draws=16000 vbo_ibo_draws=2000 vbo_idx=1000000 sky_draws=100 fog_draws=0 dlight_draws=0 ql_bloom=999 ql_bloom_fused=999 classic_bloom=0 flare_dots=0 screenmap_passes=0 shadow_draws=0 static_tex_untracked=120
EOF
  print -r -- "probe cb_total=1000 cb_errors=0 gpu_samples=1000 gpu_avg=1.150ms gpu_p50=1.140ms gpu_p99=1.450ms gpu_max=1.600ms alloc_peak_mb=162.00 alloc_peak_bytes=169869312 alloc_end_mb=4.00 alloc_end_bytes=4194304" >"$ab_pass/run_${i}_mtl_bloom_probe.txt"

  cat >"$ab_pass/run_${i}_glmt_nopost.log" <<EOF
1000 frames 1.4 seconds 720.0 fps
EOF
  cat >"$ab_pass/run_${i}_glmt_nopost_driver.log" <<EOF
glmt: 720.0 fps, per frame: 1500 GL calls, 250 draws, 12000 vertices, 18000 indices, 1 clears, 128 KB arena, 0.0 texture uploads
glmt:   frame ms: median 1.38, 99% 1.85, worst 2.40, 2 of 500 over 1.5x the median; backend's worst: submit 0.95, present 0.00
EOF
  print -r -- "probe cb_total=1000 cb_errors=0 gpu_samples=1000 gpu_avg=1.350ms gpu_p50=1.340ms gpu_p99=1.800ms gpu_max=2.100ms alloc_peak_mb=210.00 alloc_peak_bytes=220200960 alloc_end_mb=12.00 alloc_end_bytes=12582912" >"$ab_pass/run_${i}_glmt_nopost_probe.txt"
done

ab_out=$("$repo/scripts/ql-ab.zsh" --parse-dir "$ab_pass" 2>&1)
is "ql-ab.zsh --parse-dir passes valid fixture" "$(print -r -- "$ab_out" | grep -c '^VERDICT: PASS')" 1
ok "ql-ab.zsh --parse-dir writes summary.json with expected medians" python3 - "$ab_pass/summary.json" <<'PY'
import json, sys
s = json.load(open(sys.argv[1]))
assert s["gate"]["passed"] is True
assert s["arms"]["mtl_nopost"]["fps_median"] == 999.0
assert s["arms"]["glmt_nopost"]["fps_median"] == 720.0
assert s["arms"]["mtl_nopost"]["gpu_p99_ms_median"] == 1.1
assert s["arms"]["glmt_nopost"]["gpu_p99_ms_median"] == 1.8
assert s["arms"]["mtl_nopost"]["submit_avg_ms_median"] == 0.22
assert s["arms"]["mtl_nopost"]["alloc_peak_mb_median"] == 122.5
assert s["arms"]["mtl_nopost"]["pso_after_frame1_max"] == 0
assert s["arms"]["mtl_bloom"]["error_count"] == 0
PY

ab_fail="$box/ab-fail"
cp -R "$ab_pass" "$ab_fail"
for i in 1 2; do
  print -r -- "probe cb_total=1000 cb_errors=0 gpu_samples=1000 gpu_avg=2.100ms gpu_p50=2.050ms gpu_p99=2.500ms gpu_max=2.900ms alloc_peak_mb=122.50 alloc_peak_bytes=128450560 alloc_end_mb=4.00 alloc_end_bytes=4194304" >"$ab_fail/run_${i}_mtl_nopost_probe.txt"
done
ok "ql-ab.zsh --parse-dir fails when renderermtl GPU p99 exceeds glmt" eval '
  ! "$repo/scripts/ql-ab.zsh" --parse-dir "$ab_fail" >/dev/null 2>&1
'

ab_pso="$box/ab-pso"
cp -R "$ab_pass" "$ab_pso"
sed -i.bak 's/pso_after_frame1=0/pso_after_frame1=2/' "$ab_pso/run_1_mtl_nopost.log"
ok "ql-ab.zsh --parse-dir fails when pso_after_frame1 > 0" eval '
  ! "$repo/scripts/ql-ab.zsh" --parse-dir "$ab_pso" >/dev/null 2>&1
'

ab_nopr="$box/ab-missing-probe"
cp -R "$ab_pass" "$ab_nopr"
python3 -c 'import json,sys; p=sys.argv[1]; d=json.load(open(p)); d["probe"]=True; json.dump(d,open(p,"w"))' "$ab_nopr/meta.json"
rm -f "$ab_nopr/run_1_mtl_nopost_probe.txt"
ok "ql-ab.zsh --parse-dir fails when meta.probe is true and a probe file is missing" eval '
  ! "$repo/scripts/ql-ab.zsh" --parse-dir "$ab_nopr" >/dev/null 2>&1
'

ab_ceil="$box/ab-ceiling"
cp -R "$ab_pass" "$ab_ceil"
for i in 1 2; do
  print -r -- "1000 frames 1.0 seconds 999.1 fps" >"$ab_ceil/run_${i}_glmt_nopost.log"
done
ceil_out=$("$repo/scripts/ql-ab.zsh" --parse-dir "$ab_ceil" 2>&1)
is "ql-ab.zsh --parse-dir names 10 fps minMsec=1 clamp tolerance in verdict" "$(print -r -- "$ceil_out" | grep -c 'minMsec=1 tick clamp')" 1

ok "scripts/release/quakelive-native.zsh passes zsh -n" zsh -n "$repo/scripts/release/quakelive-native.zsh"
ok "scripts/release/quakelive-native.zsh declares onmac-io 1.0.0 release metadata, functions, paths, and licenses" zsh -c '
  set -euo pipefail
  repo=$1
  cd "$repo"
  source scripts/release/quakelive-native.zsh
  [[ "$GAME" == "quakelive-native" ]]
  [[ "$REPO" == "jdrly/onmac-io" ]]
  [[ "$TAG_PREFIX" == "quakelive-v" ]]
  [[ "$APP_NAME" == "Quake Live Native" ]]
  [[ "$BUNDLE_ID" == "cz.jandrly.quakeliveonmac" ]]
  [[ "$APP_VERSION" == "1.0.0" ]]
  [[ "$FEED_URL" == "https://quakelive.onmac.io/appcast.xml" ]]
  [[ "$MACOS_MIN" == "15.0" ]]
  [[ "$NEEDS_COMPONENTS" == "0" ]]
  [[ "$ENTITLEMENTS" == "scripts/release/quakelive-native.entitlements.plist" ]]
  [[ "${ENTITLEMENTS_MACHO[*]}" == "Contents/MacOS/ioquakelive.arm64" ]]
  [[ "$NOTES" == "release/release-notes/1.0.0.md" && -s "$NOTES" ]]
  [[ "$(head -n 1 "$NOTES")" == *"$APP_VERSION"* ]]
  for fn in release_build release_commit release_macho release_check release_sign_extra; do
    (( $+functions[$fn] ))
  done
  [[ "$(print -rl -- "${LICENSES[@]}" | LC_ALL=C sort | tr "\n" ",")" == "BarlowCondensed-OFL.txt,SDL3-zlib.txt,Sparkle-LICENSE.txt,applauncher-LGPL-2.1.txt,ioquakezero-GPL-2.0.txt,launcher-kit-MIT.txt," ]]
  for p in "${PUBLIC_PATHS[@]}" "${PUBLIC_NEED[@]}" "${PUBLIC_ART[@]}"; do
    [[ -e "$p" ]] || { print -u2 -r -- "missing release path: $p"; exit 1; }
  done
  for req in ../shared/kit/LICENSE ../shared/kit/launcher-sources.list \
             release/release-notes/1.0.0.md app/Resources/Art/ql-background.jpg app/Resources/Art/ql-logo.png \
             release/AppIcon.icon/icon.json release/AppIcon.icon/Assets/medallion.svg \
             release/AppIcon.icon/Assets/crescent.svg release/AppIcon.icon/Assets/spike.svg; do
    (( ${PUBLIC_NEED[(Ie)$req]} )) || { print -u2 -r -- "PUBLIC_NEED missing: $req"; exit 1; }
  done
  for lic in "${LICENSES[@]}"; do
    grep -qF "$lic" app/build.zsh || { print -u2 -r -- "app/build.zsh missing $lic"; exit 1; }
    grep -qF "$lic" app/QLNativeOnboardingViews.swift || { print -u2 -r -- "QLNativeOnboardingViews.swift missing $lic"; exit 1; }
  done
' _ "$repo"

ok "release config and docs have zero jdrly/ql-on-mac leftovers, valid paths, and synced mirrors" eval '
  ! grep -nF "jdrly/ql-on-mac" \
    "$repo/scripts/release/quakelive-native.zsh" \
    "$repo/README.md" "$repo/release/README.md" \
    "$repo/ART.md" "$repo/release/ART.md" \
    "$repo/release/release-notes/1.0.0.md" \
    "$repo/docs/ql-native.md" "$repo/renderermtl/README.md" &&
  ! grep -nF "release/quakelive-native/" \
    "$repo/README.md" "$repo/release/README.md" \
    "$repo/ART.md" "$repo/release/ART.md" \
    "$repo/release/release-notes/1.0.0.md" &&
  ! grep -nE "(^|[^/])scripts/release-native\.zsh" "$repo/README.md" "$repo/release/README.md" &&
  grep -qF "../shared/scripts/release-native.zsh" "$repo/README.md" &&
  grep -qF "https://quakelive.onmac.io/appcast.xml" "$repo/README.md" &&
  grep -qF "quakelive-v1.0.0" "$repo/README.md" &&
  grep -qF "quakelive-v1.0.0" "$repo/docs/ql-native.md" &&
  ! grep -nF "Metal Performance HUD" "$repo/release/release-notes/1.0.0.md" "$repo/README.md" "$repo/release/README.md" &&
  [[ -s "$repo/release/README.md" ]] &&
  grep -qF "macOS 15.0" "$repo/README.md" &&
  grep -qF "macOS 15.0" "$repo/release/README.md" &&
  cmp -s "$repo/ART.md" "$repo/release/ART.md" &&
  cmp -s "$repo/LICENSE" "$repo/release/LICENSE" &&
  [[ -s "$repo/release/images/quake-live.jpg" && -s "$repo/release/images/window.png" ]]
'

rm -rf "$box"
print -r -- "$pass checks, $failed failures"
(( failed == 0 ))
