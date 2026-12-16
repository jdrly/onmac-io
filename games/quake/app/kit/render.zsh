#!/bin/zsh
# Compiles the kit alone and draws its component sheet in every theme, as PNGs, without showing
# anything (on a Mac). The first thing to run after a change to the kit: it needs no app.
#
#   app/kit/render.zsh [folder]     default work/kit-renders
set -euo pipefail
here="${0:A:h}"
repo="${here:h:h}"
[[ "$(uname -s)" == Darwin ]] || { print -u2 "this draws with AppKit: run it on a Mac"; exit 1; }
out="${1:-$repo/work/kit-renders}"
build="$here/.build"
mkdir -p "$build" "$out"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -parse-as-library -O -target arm64-apple-macos26.5 -o "$build/kit-gallery" "$here"/Sources/*.swift "$here/tools/GalleryMain.swift"
QUAKE_KIT_RESOURCES="$here/Resources" "$build/kit-gallery" "${out:A}"
