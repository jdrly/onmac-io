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
python3 - "$header" "$out"/**/*.o(.) <<'PY'
import os, sys, time
header, *objects = sys.argv[1:]
newer = int(max(map(os.path.getmtime, objects))) + 1
time.sleep(max(0, newer - time.time()))
os.utime(header, (newer, newer))
PY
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

gamecode="$QLN_OFFSCREEN_HOME/gamecode"
rm -rf "$gamecode"; mkdir -p "$gamecode"
unzip -q -o "$QLN_APP_RES/baseq3/qzbin.pk3" 'cgame*' 'qagame*' -d "$gamecode" || die "I could not unpack cgame/qagame from qzbin.pk3"
libs=("$gamecode"/{cgame,qagame}*(N))
(( $#libs == 2 )) || die "I expected cgame and qagame in qzbin.pk3, found: ${libs:t}"
for lib in $libs; do
  (( $(strings -a "$lib" | grep -cx baseqz) > 0 )) || die "I expected GAME_VERSION baseqz in ${lib:t}"
done
offscreen 60 "$(prepare_3d_probe_fixture)" "$QLN_OFFSCREEN_HOME" +set sv_pure 1 +devmap qlm_box ffa +wait 20 +com_basegame +sv_referencedPakNames +quit
grep -Fq 'gamename: baseqz' "$LOGS/ql-native.log" || die "I expected qagame to report gamename: baseqz in $LOGS/ql-native.log"
grep -Eq '"com_basegame" is:"baseq3' "$LOGS/ql-native.log" || die "I expected com_basegame baseq3 in $LOGS/ql-native.log"
grep -Fq 'CL_InitCGame:' "$LOGS/ql-native.log" || die "I expected cgame to finish CL_InitCGame in $LOGS/ql-native.log"
grep -Eq '"sv_referencedPakNames" is:"baseq3/pak00' "$LOGS/ql-native.log" || die "I expected sv_pure pak names under baseq3/ in $LOGS/ql-native.log"
! grep -Fq 'game mismatch' "$LOGS/ql-native.log" || die "I found a cgame/server game mismatch in $LOGS/ql-native.log"
