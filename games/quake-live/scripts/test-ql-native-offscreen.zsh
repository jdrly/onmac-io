#!/bin/zsh
set -euo pipefail
source "${0:A:h}/ql-native.zsh" status >/dev/null
need_built
acquire_lock
enable_ccache
sdl_path

header="$QLN_SRC/code/renderercommon/tr_public.h"
out="$QLN_BUILD/ioquakezero/release-$QLN_PLATFORM-$QLN_ARCH"
[[ -f "$header" ]] || die "I could not find $header"
sleep 1
touch -c "$header"
build_ioquakezero
for obj in client/cl_main.o renderermtl/{tr_main,tr_init,sdl_glimp}.o; do
  [[ -f "$out/$obj" && ! "$out/$obj" -ot "$header" ]] || die "I found a stale $obj after changing tr_public.h"
done
install_ioquakezero

QLN_SHOT_SIZE=3840x2160 offscreen 60 "$(prepare_probe_fixture)" "$QLN_OFFSCREEN_HOME" \
  +set com_workers 4 +wait 3 +quit
for marker in 'SDL using driver "dummy"' 'Initializing Metal display (offscreen)' 'display (3840x2160 pixels)'; do
  grep -Fq "$marker" "$LOGS/ql-native.log" || die "I expected $marker in $LOGS/ql-native.log"
done
grep -E 'renderermtl: shutdown complete|renderermtl-null shutdown: frames=[1-9]' "$LOGS/ql-native.log" ||
  die "I did not see a clean renderer shutdown"
