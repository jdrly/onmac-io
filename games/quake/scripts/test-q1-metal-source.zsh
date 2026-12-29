#!/bin/zsh
set -uo pipefail
repo="${0:A:h:h}"
box="${1:-${TMPDIR:-/tmp}/q1-metal-source-test.$$}"
[[ "$box" == /* ]] || box="$PWD/$box"
rm -rf "$box"; mkdir -p "$box"
box="${box:A}"

export HOME="$box/home"
mkdir -p "$HOME"
export QL_WORK="$box/work"
source "${repo:h}/shared/scripts/common.zsh"

pass=0 failed=0
ok() {
  local what=$1; shift
  if "$@" >/dev/null 2>&1; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $what"; fi
}
is() {
  if [[ "$2" == "$3" ]]; then pass=$((pass + 1)); else failed=$((failed + 1)); print -r -- "FAIL: $1: got '$2', wanted '$3'"; fi
}

ok "q1-metal.zsh exists, is executable, and passes zsh -n" eval '
  [[ -x "$repo/scripts/q1-metal.zsh" ]] && zsh -n "$repo/scripts/q1-metal.zsh" &&
  [[ -x "$repo/scripts/release/quake-native.zsh" ]] && zsh -n "$repo/scripts/release/quake-native.zsh" &&
  [[ -x "$repo/scripts/q1-metal-ab.zsh" ]] && zsh -n "$repo/scripts/q1-metal-ab.zsh" &&
  [[ -x "$repo/scripts/test-q1-metal-bundle.zsh" ]] && zsh -n "$repo/scripts/test-q1-metal-bundle.zsh" &&
  [[ -x "$repo/scripts/test-q1-metal-ab.zsh" ]] && zsh -n "$repo/scripts/test-q1-metal-ab.zsh" &&
  [[ -x "$repo/app/build.zsh" ]] && zsh -n "$repo/app/build.zsh" &&
  [[ -x "$repo/app/test-handover.zsh" ]] && zsh -n "$repo/app/test-handover.zsh"
'
ok "q1-metal.zsh status runs cleanly when unbuilt" eval '
  out=$("$repo/scripts/q1-metal.zsh" status 2>&1) &&
  print -r -- "$out" | grep -q "^version=not built$" &&
  print -r -- "$out" | grep -q "^binary=missing$"
'

lock_dir="$box/build.lock"
lock_out=$(zsh -c "
  set -euo pipefail
  UNAME_S=Darwin
  export Q1M_BUILD_LOCK='$lock_dir'
  die() { print -r -- \"DIE:\$*\"; exit 1; }
  eval \"\$(sed -n '/^zmodload zsh\/system$/,/^TRAPTERM()/p' '$repo/scripts/q1-metal.zsh')\"
  acquire_lock
  x=\$(true)
  ( true )
  [[ -d '$lock_dir' ]] && print held_after_subshells=1 || print held_after_subshells=0
  ( acquire_lock ) && print second_acquired=1 || print second_refused=1
  [[ -d '$lock_dir' ]] && print still_held_after_refusal=1 || print still_held_after_refusal=0
" 2>&1)
is "build lock stays held across subshells" "$(print -r -- "$lock_out" | grep -c '^held_after_subshells=1$')" 1
is "concurrent build refused while lock held" "$(print -r -- "$lock_out" | grep -c '^second_refused=1$')" 1
is "build lock still held after refusal" "$(print -r -- "$lock_out" | grep -c '^still_held_after_refusal=1$')" 1
ok "build lock released on exit" test ! -e "$lock_dir"
mkdir -p "$lock_dir"
ok "refused fetch does not steal existing lock" eval '! Q1M_BUILD_LOCK="$lock_dir" "$repo/scripts/q1-metal.zsh" fetch >/dev/null 2>&1 && [[ -d "$lock_dir" ]]'
rmdir "$lock_dir"

{
  print -rl -- "Building zlib:arm64-osx@1.3.1..." "CMake Error at vcpkg_download_distfile.cmake:40 (message):" \
    "error: building zlib:arm64-osx failed with: BUILD_FAILED" \
    "Please ensure you're using the latest port files with \`git pull\` and \`vcpkg update\`." "::group::issue_body.md" \
    "<details><summary>/buildtrees/zlib/install-arm64-osx-dbg-out.log</summary>" "adler32.c:166:2: error: broken" "</details>" \
    "<details><summary>vcpkg.json</summary>"
  for n in {1..60}; do print -r -- "manifest line $n"; done
} >"$box/vcpkg.log"
vcpkg_out=$(zsh -c 'eval "$(sed -n "/^vcpkg_errors() {$/,/^}$/p" "$1")"; vcpkg_errors "$2"' _ "$repo/scripts/q1-metal.zsh" "$box/vcpkg.log")
ok "a failed vcpkg install shows its error and compiler output, not the manifest" eval '
  [[ "$vcpkg_out" == *"CMake Error at"*"failed with: BUILD_FAILED"*"adler32.c:166:2: error: broken"* && "$vcpkg_out" != *"manifest line"* ]]'
print -r -- "curl: (22) bootstrap failed" >"$box/vcpkg.log"
is "a failed vcpkg bootstrap shows its log" "$(zsh -c 'eval "$(sed -n "/^vcpkg_errors() {$/,/^}$/p" "$1")"; vcpkg_errors "$2"' _ "$repo/scripts/q1-metal.zsh" "$box/vcpkg.log")" "curl: (22) bootstrap failed"

ok "read-only ezQuake patches 0003-0005 exist" eval '
  [[ -f "$repo/patches/ezquake/0003-vcpkg-without-speex.patch" &&
     -f "$repo/patches/ezquake/0004-osx-raw-mouse.patch" &&
     -f "$repo/patches/ezquake/0005-zoom-cvars.patch" ]]
'

metal_patches=("$repo"/patches/ezquake-metal/*.patch(N))
is "patches/ezquake-metal has 6 patches (0010-0015)" "${#metal_patches}" 6
for p in 0010-cmake-renderer-option-metal.patch 0011-gl-local-type-shim.patch 0012-shared-modern-pipeline-seams.patch 0013-vid-sdl2-metal-window-present.patch 0014-online-and-bot-matches.patch 0015-restart-and-archive-paths.patch; do
  ok "patch $p exists" test -f "$repo/patches/ezquake-metal/$p"
done

ok "q1-metal.zsh references read-only 0003-0005 and never 0001 or 0002" eval '
  grep -q "0003-vcpkg-without-speex.patch" "$repo/scripts/q1-metal.zsh" &&
  grep -q "0004-osx-raw-mouse.patch" "$repo/scripts/q1-metal.zsh" &&
  grep -q "0005-zoom-cvars.patch" "$repo/scripts/q1-metal.zsh" &&
  ! grep -qE "0001-|0002-" "$repo/scripts/q1-metal.zsh"
'

ok "q1-metal.zsh builds SDL2 with zero OpenGL/Vulkan and Metal ON" eval '
  grep -q -- "-DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF -DSDL_VULKAN=OFF -DSDL_METAL=ON" "$repo/scripts/q1-metal.zsh"
'

ok "q1-metal.zsh uses Quake Native bundle name/ID, q1native launcher, and unconditional Darwin put_icon" eval '
  grep -q "Q1M_BUNDLE_NAME=\"\${Q1M_BUNDLE_NAME:-Quake Native}\"" "$repo/scripts/q1-metal.zsh" &&
  grep -q "Q1M_BUNDLE_ID=\"\${Q1M_BUNDLE_ID:-cz.jandrly.quakenative}\"" "$repo/scripts/q1-metal.zsh" &&
  grep -q "Q1M_BUNDLE_ID=\"\${Q1M_BUNDLE_ID:-cz.jandrly.quakenative.pack}\"" "$repo/scripts/q1-metal.zsh" &&
  grep -q "app/build.zsh" "$repo/scripts/q1-metal.zsh" &&
  grep -q "app/.build" "$repo/scripts/q1-metal.zsh" &&
  grep -q "game=quake-metal" "$repo/scripts/q1-metal.zsh" &&
  ! grep -q "Q1M_RELEASE.*put_icon" "$repo/scripts/q1-metal.zsh"
'

ok "app/ Swift 6 launcher files exist, use shared shell + Q1 art, and stay isolated from Q3/QL/glmt/preview" eval '
  [[ -f "$repo/app/Q1Theme.swift" &&
     -f "$repo/app/Q1NativeUpdates.swift" &&
     -f "$repo/app/Q1NativeOnboardingModel.swift" &&
     -f "$repo/app/Q1NativeOnboardingViews.swift" &&
     -f "$repo/app/Q1NativeMain.swift" &&
     -f "$repo/app/Resources/Art/q1-background.jpg" &&
     -f "$repo/app/Resources/Art/q1-logo.png" ]] &&
  [[ "$(sha256_of "$repo/app/Resources/Art/q1-background.jpg")" == "2a46b4f1ecf591c97200e069b617304459126e04b5f3a88ed04c2346c1bb674e" ]] &&
  [[ "$(sha256_of "$repo/app/Resources/Art/q1-logo.png")" == "50383c8d897649b3f88650d3865db008f4dd430c8e88780e90468daf21dc657f" ]] &&
  ! grep -rnE "Q3Native|Q3Theme|Q3M_|Q3N_|QLM_|/Users/jd|LAUNCHER_PREVIEW" "$repo/app" &&
  grep -q "Resources/Art/q1-background.jpg" "$repo/app/build.zsh" &&
  grep -q "launcher-sources.list" "$repo/app/build.zsh" &&
  ! grep -qE "docs/design-assets|docs/designs" "$repo/app/build.zsh" &&
  ! grep -qE "docs/design-assets/q1-|docs/designs" "$repo/scripts/q1-metal.zsh" &&
  grep -q "download_depot 2310 2311" "$repo/app/Q1NativeOnboardingModel.swift" &&
  grep -q "Q1NativeDepotWatcher" "$repo/app/Q1NativeOnboardingModel.swift" &&
  grep -q "Q1NativeWindowLevel" "$repo/app/Q1NativeOnboardingViews.swift" &&
  grep -q "LauncherShellView" "$repo/app/Q1NativeOnboardingViews.swift" &&
  grep -q "LauncherProfile.q1" "$repo/app/Q1NativeOnboardingViews.swift" &&
  grep -q "LauncherReleasesModel.github" "$repo/app/Q1NativeOnboardingViews.swift" &&
  grep -q "Performance HUD" "$repo/app/Q1NativeOnboardingViews.swift" &&
  ! grep -q "Metal Performance HUD" "$repo/app/Q1NativeOnboardingViews.swift" &&
  grep -q "Q1NativeFastPath" "$repo/app/Q1NativeMain.swift" &&
  grep -q "cl_independentPhysics" "$repo/scripts/q1-metal.zsh" &&
  grep -q "r_enemyskincolor" "$repo/scripts/q1-metal.zsh" &&
  grep -q -- "-condebug" "$repo/app/Q1NativeOnboardingModel.swift" &&
  grep -q "Q1M_STATS" "$repo/app/Q1NativeOnboardingModel.swift" &&
  grep -q "Q1M_FLIP_TRACE" "$repo/app/Q1NativeOnboardingModel.swift"
'

ok "q1mtl/ core files and shader manifest exist" eval '
  [[ -f "$repo/q1mtl/README.md" &&
     -f "$repo/q1mtl/CMakeLists.q1mtl.cmake" &&
     -f "$repo/q1mtl/q1mtl_gltypes.h" &&
     -f "$repo/q1mtl/q1mtl_shared.h" &&
     -f "$repo/q1mtl/mtl_shaders.h" &&
     -f "$repo/q1mtl/mtl_shaders.c" &&
     -f "$repo/q1mtl/mtl_common.h" &&
     -f "$repo/q1mtl/mtl_common.c" &&
     -f "$repo/q1mtl/mtl_local.h" &&
     -f "$repo/q1mtl/mtl_vertex.h" &&
     -f "$repo/q1mtl/mtl_device.m" &&
     -f "$repo/q1mtl/mtl_present.m" &&
     -f "$repo/q1mtl/mtl_sdl.m" &&
     -f "$repo/q1mtl/mtl_misc.m" &&
     -f "$repo/q1mtl/mtl_buffers.m" &&
     -f "$repo/q1mtl/mtl_texture.m" &&
     -f "$repo/q1mtl/mtl_texture_arrays.m" &&
     -f "$repo/q1mtl/mtl_lightmaps.m" &&
     -f "$repo/q1mtl/mtl_state.m" &&
     -f "$repo/q1mtl/mtl_pipeline.m" &&
     -f "$repo/q1mtl/mtl_world.m" &&
     -f "$repo/q1mtl/mtl_aliasmodel.m" &&
     -f "$repo/q1mtl/mtl_md3.m" &&
     -f "$repo/q1mtl/mtl_sprite3d.m" &&
     -f "$repo/q1mtl/mtl_draw.m" &&
     -f "$repo/q1mtl/mtl_framebuffer.m" &&
     -f "$repo/q1mtl/mtl_post.m" &&
     -f "$repo/q1mtl/shaders/q1_common.h" &&
     -f "$repo/q1mtl/tools/q1mtlshadercheck.m" &&
     -f "$repo/q1mtl/tools/mkq1fixture.c" &&
     -f "$repo/q1mtl/tools/pngcheck.c" &&
     -f "$repo/q1mtl/mtl_null.c" &&
     -f "$repo/q1mtl/mtl_main.m" ]]
'

ok "q1mtl/ source files use Q1M_* env vars with zero QLM_* leftovers" eval '
  ! grep -rn --include="*.c" --include="*.m" --include="*.h" "QLM_" "$repo/q1mtl"
'

ok "q1mtl/ enforces Apple Silicon presenter and attachment invariants" eval '
  grep -q "framebufferOnly = NO" "$repo/q1mtl/mtl_device.m" &&
  grep -q "maximumDrawableCount = 3" "$repo/q1mtl/mtl_device.m" &&
  grep -q "\[dev newCommandQueue\]" "$repo/q1mtl/mtl_device.m" &&
  ! grep -q "newCommandQueueWithMaxCommandBufferCount" "$repo/q1mtl/mtl_device.m" &&
  grep -q "MTLStorageModeMemoryless" "$repo/q1mtl/mtl_device.m" &&
  grep -q "QOS_CLASS_USER_INTERACTIVE" "$repo/q1mtl/mtl_present.m" &&
  grep -q "copyFromTexture:" "$repo/q1mtl/mtl_present.m" &&
  grep -q "CVDisplayLinkStop" "$repo/q1mtl/mtl_present.m" &&
  grep -q "CVDisplayLinkRelease" "$repo/q1mtl/mtl_present.m" &&
  grep -q "SDL_Metal_DestroyView" "$repo/q1mtl/mtl_sdl.m" &&
  grep -q "MTLResourceHazardTrackingModeUntracked" "$repo/q1mtl/mtl_buffers.m" &&
  grep -q "MTLHazardTrackingModeUntracked" "$repo/q1mtl/mtl_texture.m" &&
  grep -q "MTLFunctionConstantValues" "$repo/q1mtl/mtl_pipeline.m" &&
  grep -q "MTL_ProgramsPrecreate" "$repo/q1mtl/mtl_pipeline.m" &&
  grep -q "0xFFFFFFFF" "$repo/q1mtl/mtl_draw.m" &&
  grep -q "drawPrimitives:MTLPrimitiveTypeTriangle" "$repo/q1mtl/mtl_aliasmodel.m" &&
  grep -q "computeCommandEncoder" "$repo/q1mtl/mtl_lightmaps.m" &&
  grep -q "lighting_cs" "$repo/q1mtl/mtl_pipeline.m" &&
  grep -q "0xFFFFFFFF" "$repo/q1mtl/mtl_sprite3d.m" &&
  grep -q "MTLStorageModeMemoryless" "$repo/q1mtl/mtl_framebuffer.m" &&
  grep -q "MTLStoreActionMultisampleResolve" "$repo/q1mtl/mtl_device.m" &&
  grep -q "MTLGPUFamilyApple1" "$repo/q1mtl/mtl_post.m" &&
  grep -q "Q1M_INPLACE_GAMMA" "$repo/q1mtl/mtl_post.m" &&
  grep -q "Q1M_FORCE_PRESENT_PASS" "$repo/q1mtl/mtl_post.m" &&
  grep -q "Q1M_PROG_GAMMA_INPLACE" "$repo/q1mtl/mtl_post.m" &&
  grep -q "feature-check)" "$repo/scripts/q1-metal.zsh"
'

ok "q1mtl/ contains no OpenGL/Vulkan/MoltenVK/glmt #include or #import" eval '
  ! grep -rnE "^[[:space:]]*#[[:space:]]*(include|import)[[:space:]]*[<\"][^>\"]*(OpenGL/|GL/gl|SDL_opengl|vulkan|MoltenVK|glmt)" "$repo/q1mtl"
'

ok "q1mtl/ source files contain no runtime MSL compilation (newLibraryWithSource)" eval '
  ! grep -rn --include="*.c" --include="*.m" --include="*.h" --include="*.metal" --include="*.cmake" "newLibraryWithSource" "$repo/q1mtl"
'

ok "patches/ezquake-metal/ never reference glmt, renderermtl, or MoltenVK" eval '
  ! grep -rnE "glmt|renderermtl|MoltenVK" "$repo/patches/ezquake-metal"
'

ok "0011 touches only src/gl_local.h and routes RENDERER_OPTION_METAL to q1mtl_gltypes.h" eval '
  got=$(grep "^diff --git " "$repo/patches/ezquake-metal/0011-gl-local-type-shim.patch" | awk "{print \$3}" | sed "s|^a/||")
  [[ "$got" == "src/gl_local.h" ]] &&
  grep -q "q1mtl/q1mtl_gltypes.h" "$repo/patches/ezquake-metal/0011-gl-local-type-shim.patch"
'

ok "0013 touches only src/vid_sdl2.c" eval '
  got=$(grep "^diff --git " "$repo/patches/ezquake-metal/0013-vid-sdl2-metal-window-present.patch" | awk "{print \$3}" | sed "s|^a/||")
  [[ "$got" == "src/vid_sdl2.c" ]]
'

ok "release script and docs contain no stale template paths, tag refs, or publish commands" eval '
  version=$(sed -n "s/^version=//p" "$repo/scripts/release/quake-native.zsh") &&
  [[ "$(head -1 "$repo/release/release-notes/$version.md")" == "## Quake Native $version" ]] &&
  grep -qF "tree/quake1-v$version" "$repo/release/release-notes/$version.md" &&
  grep -qF "Quake-Native-$version.dmg" "$repo/README.md" && grep -qF "(tag \`quake1-v$version\`)" "$repo/README.md" &&
  grep -qF "### 7. Quake Native $version release checklist" "$repo/docs/q1-metal.md" &&
  grep -qF "gh release create quake1-v$version " "$repo/docs/q1-metal.md" &&
  grep -qF "quake-native/$version-dry-run/Quake-Native-$version.dmg" "$repo/../../.github/workflows/q1-metal.yml" &&
  ! grep -qF "—" "$repo/release/release-notes/$version.md" &&
  ! grep -qE "example/quake-native|app/scripts/check-appcast\.swift|releases/latest/download/appcast\.xml|releases/download/v\\\$version/|gh release|git push|git tag" "$repo/scripts/release/quake-native.zsh" &&
  ! grep -rnE "example/quake-native|tag \`v1\.0\.0" "$repo/README.md" "$repo/ART.md" "$repo/docs/q1-metal.md" "$repo/release/release-notes"
'

sprite_dir="$box/sprite"
mkdir -p "$sprite_dir"
cat >"$sprite_dir/quakedef.h" <<'EOF'
typedef unsigned char byte;
enum { fogcalc_none, fogcalc_exp, fogcalc_exp2, fogcalc_linear };
extern struct { int fog_render, fog_calculation; } r_refdef2;
EOF
cat >"$sprite_dir/gl_model.h" <<'EOF'
#include <stddef.h>
typedef enum { SPR_SINGLE = 0, SPR_GROUP } spriteframetype_t;
typedef struct { int width; int texture; } mspriteframe_t;
typedef struct { mspriteframe_t frame; float interval; } mspriteframe2_t;
typedef struct { spriteframetype_t type; int numframes; int offset; } mspriteframedesc2_t;
typedef struct { int numframes; mspriteframedesc2_t frames[4]; } msprite2_t;
EOF
cat >"$sprite_dir/test.c" <<'EOF'
#include "mtl_common.h"
#include "q1mtl_shared.h"

__typeof__(r_refdef2) r_refdef2;

int main(void)
{
	struct { msprite2_t sprite; mspriteframe_t single; mspriteframe2_t group[3]; } s = {
		.sprite = { 4, {
			{ SPR_SINGLE, 1, (int)sizeof(msprite2_t) },
			{ SPR_GROUP, 3, (int)(sizeof(msprite2_t) + sizeof(mspriteframe_t)) },
			{ SPR_SINGLE, 1, 0 },
			{ SPR_GROUP, 0, (int)sizeof(msprite2_t) }
		} },
	};
	int i;

	if (q1m_sprite_frame(&s.sprite, 0, 0) != &s.single || q1m_sprite_frame(&s.sprite, 0, 1)) return 1;
	for (i = 0; i < 3; i++) {
		if (q1m_sprite_frame(&s.sprite, 1, i) != &s.group[i].frame) return 2;
	}
	if (q1m_sprite_frame(&s.sprite, 1, 3)) return 3;
	if (q1m_sprite_frame(&s.sprite, 2, 0) || q1m_sprite_frame(&s.sprite, 3, 0)) return 4;
	for (i = fogcalc_none; i <= fogcalc_linear; i++) {
		static const int want[] = { Q1M_FOG_NONE, Q1M_FOG_EXP, Q1M_FOG_EXP2, Q1M_FOG_LINEAR };
		r_refdef2.fog_calculation = i;
		r_refdef2.fog_render = 1;
		if (q1m_fog_mode() != want[i]) return 5;
		r_refdef2.fog_render = 0;
		if (q1m_fog_mode() != Q1M_FOG_NONE) return 6;
	}
	return 0;
}
EOF
ok "sprite groups expose every frame and fog modes match the shaders" eval '
  ${CC:-cc} -std=gnu11 -Wall -Wextra -Werror -I "$sprite_dir" -I "$repo/q1mtl" -o "$sprite_dir/test" "$sprite_dir/test.c" "$repo/q1mtl/mtl_common.c" && "$sprite_dir/test"
'

ez_src="${Q1M_SRC:-$repo/work/q1-metal/src/ezquake}"
if [[ -d "$ez_src/.git" ]] && git -C "$ez_src" cat-file -e "b2d448f2c5ac4be4ec40c03dcc9a018c1f837deb^{commit}" 2>/dev/null; then
  tmp_ez="$box/ezquake-check"
  git clone --quiet --no-checkout "$ez_src" "$tmp_ez"
  git -C "$tmp_ez" checkout --quiet --force --detach b2d448f2c5ac4be4ec40c03dcc9a018c1f837deb
  ok "all 9 patches (0003-0005 + 0010-0015) apply cleanly to pinned ezQuake 3.6.9" git -C "$tmp_ez" apply \
    "$repo/patches/ezquake/0003-vcpkg-without-speex.patch" \
    "$repo/patches/ezquake/0004-osx-raw-mouse.patch" \
    "$repo/patches/ezquake/0005-zoom-cvars.patch" \
    "$repo/patches/ezquake-metal/0010-cmake-renderer-option-metal.patch" \
    "$repo/patches/ezquake-metal/0011-gl-local-type-shim.patch" \
    "$repo/patches/ezquake-metal/0012-shared-modern-pipeline-seams.patch" \
    "$repo/patches/ezquake-metal/0013-vid-sdl2-metal-window-present.patch" \
    "$repo/patches/ezquake-metal/0014-online-and-bot-matches.patch" \
    "$repo/patches/ezquake-metal/0015-restart-and-archive-paths.patch"
else
  print -r -- "SKIP: $ez_src not fetched; run scripts/q1-metal.zsh fetch to verify patch application"
fi

rm -rf "$box"
print -r -- "$pass checks, $failed failures"
(( failed == 0 ))
