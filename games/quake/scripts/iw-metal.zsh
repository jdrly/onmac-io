#!/bin/zsh
set -euo pipefail

root=${0:A:h:h}
work=${IW_WORK:-$root/work/iw-metal}
work=${work:A}
cache=${IW_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/q1-metal}
cache=${cache:A}
pin=1eabd0df21130e55d94496c7af177e2dcbed75df
tag=v0.8.2
mirror=$cache/ironwail-$pin.git
patches=$root/patches/ironwail
src=$work/src
build=$work/build
sdl=SDL2-2.32.10.tar.gz
archive=$cache/downloads/$sdl
digest=5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165

die() { print -ru2 -- "iw-metal: $*"; exit 1; }

check_pin() { [[ $(git -C "$1" rev-parse "refs/tags/$tag^{commit}") == $pin ]] || die "Ironwail pin mismatch"; }

checkout() (
    local -a series=($patches/*.patch(N))
    [[ "${(j: :)${series[@]:t}}" == "0001-zone.patch 0002-renderer.patch 0003-profile.patch" ]] || die "unexpected patch order"
    [[ $(shasum -a 256 <"$series[1]") == "75c085e4bb0f951553323e9566c3903b87e16b62d16f6787b3b410db915cc05b  -" &&
       $(shasum -a 256 <"$series[2]") == "cff19f5f449ba896c1f753ab547df7c6f02c8570d7c42a41faf09a88d3953f64  -" &&
       $(shasum -a 256 <"$series[3]") == "55dd03e05419239bd9cd9722698f61b019cbe2de4ecbc7af78e3369bf4b59ba0  -" ]] || die "patch checksum mismatch"
    mkdir "$stage/src"
    cd "$stage/src"
    export GIT_DIR=$mirror GIT_INDEX_FILE=$stage/index GIT_WORK_TREE=$PWD
    git ls-tree -r "$pin" Quake | grep -E '\.(c|h|m|q1)$' | git update-index --index-info
    git apply --cached --whitespace=error "${series[@]}"
    if [[ ! -e $src ]]; then
        git checkout-index -a
        mv "$stage/src" "$src"
    fi
    cd "$src"
    export GIT_WORK_TREE=$PWD
    git update-index --refresh || die "source drift in $src"
    [[ -z $(git ls-files --others) ]] || die "unexpected source in $src"
    print "Ironwail $tag $pin + ${series[@]:t}"
)

fetch() {
    mkdir -p "$cache/downloads" "$work"
    stage=$(mktemp -d "$work/fetch.XXXXXXXX")
    trap 'rm -rf -- "$stage"' EXIT
    if [[ -d $mirror ]]; then
        check_pin "$mirror"
    else
        git clone --quiet --bare --depth=1 --branch "$tag" https://github.com/andrei-drexler/ironwail.git "$stage/mirror"
        check_pin "$stage/mirror"
        mv "$stage/mirror" "$mirror"
    fi
    checkout
    if [[ ! -f $archive ]]; then
        curl -fsSL --retry 3 "https://github.com/libsdl-org/SDL/releases/download/release-2.32.10/$sdl" -o "$stage/$sdl"
        [[ $(shasum -a 256 <"$stage/$sdl") == "$digest  -" ]] || die "SDL checksum mismatch"
        mv "$stage/$sdl" "$archive"
    fi
    [[ $(shasum -a 256 <"$archive") == "$digest  -" ]] || die "SDL checksum mismatch"
}

compile_client() {
    fetch
    local launcher=""
    local -a platform=(-DSDL_STATIC=OFF -DSDL_SHARED=ON)
    if [[ $OSTYPE == darwin* ]]; then
        export MACOSX_DEPLOYMENT_TARGET=15.0
        platform=(-DSDL_STATIC=ON -DSDL_SHARED=OFF -DCMAKE_OSX_ARCHITECTURES=arm64
            -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET)
    fi
    if whence -p ccache >/dev/null; then
        export CCACHE_DIR="$cache/ccache" CCACHE_MAXSIZE=10G
        launcher=ccache
    fi
    cmake -G Ninja -B "$build" -S "$root/iwmtl" -DIW_WORK="$work" \
        -DSDL_ARCHIVE="$archive" -DSDL_DIGEST="$digest" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER_LAUNCHER="$launcher" -DCMAKE_OBJC_COMPILER_LAUNCHER="$launcher" \
        "${platform[@]}" -DSDL_TEST=OFF -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF \
        -DSDL_VULKAN=OFF -DSDL_METAL=ON -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF
    cmake --build "$build" -j 4
}

case ${1:-} in
    fetch) fetch ;;
    build) compile_client ;;
    boot) python3 -B "$root/iwmtl/tests/boot.py" "$build" ;;
    profile) python3 -B "$root/iwmtl/tests/profile.py" "$build" ;;
    audit) python3 "$root/iwmtl/tests/audit.py" "$build" ;;
    source) fetch; python3 "$root/iwmtl/tests/source.py" "$cache" ;;
    test) "$build/realloc-test"; "$build/record-test" ;;
    *) die "usage: iw-metal.zsh fetch|build|boot|profile|audit|source|test" ;;
esac
