#!/bin/zsh
# A small stand-in for nQuake's files, for tests that run scripts/q1-metal.zsh use free
# without the network: the least the script makes a game folder from.
#
#   scripts/test-q1-fixture.zsh <folder>
#
# makes <folder>/files (gpl/, non-gpl/, qsw106/) and <folder>/list, and a test then runs
#
#   Q1M_NQUAKE_URL=<folder>/files Q1M_NQUAKE_LIST=<folder>/list scripts/q1-metal.zsh use free
#
# Nothing here is id's or nQuake's: the files are a few bytes of text each. pak0.pak is "PACK"
# and a line, so a test can tell it from any other file.
set -euo pipefail
here="${0:A:h}"
ROOT="${here:h}"; SHARED="${ROOT:h}/shared"; source "$SHARED/scripts/common.zsh"
to="${1:?usage: test-q1-fixture.zsh <folder>}"
f="$to/files"
rm -rf "$f" "$to/list"
mkdir -p "$f/gpl/ezquake/configs" "$f/gpl/ezquake/sb" "$f/gpl/id1" "$f/non-gpl/qw/maps" "$f/qsw106/ID1"
print -r -- "a config of nQuake's" >"$f/gpl/ezquake/configs/default.cfg"
printf 'a text file with DOS line ends\r\n' >"$f/gpl/ezquake/configs/readme.cfg"
print -r -- "[InternetShortcut]" >"$f/gpl/ezquake/Online Manual.url"   # (nQuake has this name, with its space)
print -r -- "the maps made from id's GPL sources" >"$f/gpl/id1/gpl_maps.pk3"
print -r -- "a Windows program, left out" >"$f/gpl/ezquake.exe"
print -r -- "another, left out" >"$f/gpl/ezquake/sb/wget.exe"
printf '// nQuake runs this at every start\r\n' >"$f/non-gpl/qw/autoexec.cfg"
print -r -- "a map" >"$f/non-gpl/qw/maps/dm6.bsp"
print -r -- "PACK the shareware episode (a stand-in)" >"$f/qsw106/ID1/PAK0.PAK"
print -r -- "id's licence for it (a stand-in)" >"$f/qsw106/SLICNSE.TXT"
print -r -- "the DOS program, not used" >"$f/qsw106/QUAKE.EXE"
{
  print -r -- "# sha256, bytes, path: made by scripts/test-q1-fixture.zsh from $f"
  (
    cd "$f"
    { find gpl non-gpl -type f | LC_ALL=C sort; print -r -- qsw106/ID1/PAK0.PAK; print -r -- qsw106/SLICNSE.TXT; } |
      while IFS= read -r rel; do
        [[ "$rel" == gpl/ezquake.exe || "$rel" == gpl/ezquake/sb/wget.exe || ! -f "$rel" ]] && continue
        print -r -- "$(sha256_of "$rel") $(wc -c <"$rel" | tr -d ' ') $rel"
      done
  )
} >"$to/list"
print -r -- "$to"
