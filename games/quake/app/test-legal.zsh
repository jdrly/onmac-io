#!/bin/zsh
set -euo pipefail
here="${0:A:h}"
bin="$here/.build/FirstStart"
[[ -x "$bin" && $# == 1 ]] || { print -u2 "usage: test-legal.zsh <output folder>, after app/build.zsh"; exit 1; }
out="${1:A}"
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
cp -R "$here/.build/Resources" "$box/Resources"
export QUAKE_KIT_RESOURCES="$box/Resources"

ezquake=({ezQuake-GPL-2.0,applauncher-LGPL-2.1,Sparkle-LICENSE,BarlowCondensed-OFL,SDL2-zlib}.txt)
ironwail=(${(f)"$(sed -n '/^### Quake: Ironwail$/,/^## /s/^|.*| `\(.*\.txt\)` |$/\1/p' "$here/../../../LICENSING.md")"})

check() {
  local name=$1 file
  local -a expected=("${(@)engines/#/engine }" "${(@)notices/#/notice text of }") pictures
  rm -rf "$box/Resources/Licenses"
  rm -f "$out/$name"/*.png(N)
  mkdir "$box/Resources/Licenses"
  for file in $notices; do print -r -- "text of $file" >"$box/Resources/Licenses/$file"; done
  "$bin" --render-legal "$out/$name" >"$box/shown"
  diff <(print -rl -- $expected | sort) <(sort "$box/shown") || { print -u2 "$name: wrong engines or notices"; exit 1; }
  pictures=("$out/$name"/*.png(.L+0))
  (( $#pictures == $#notices + 2 )) || { print -u2 "$name: $#pictures pictures for $#notices notices"; exit 1; }
}

cat >"$box/Resources/VERSION" <<VERSION
ezquake 3.6.8 (b2d448f2), SDL2 2.32.10, q1mtl 0000000, built 2026-01-01 00:00:00 (macos-arm64)
commit 0000000
app 1.0.0
sparkle 2.10.0
VERSION
engines=("ezQuake 3.6.8") notices=($ezquake)
check one-engine

print "ironwail v0.8.1 (1eabd0df), SDL2 2.32.10, iwmtl 0000000" >>"$box/Resources/VERSION"
engines+=("Ironwail 0.8.1") notices=(${(u)ezquake} ${ironwail:|ezquake})
check two-engines
print "legal fixtures passed: $#ezquake and $#notices notices"
