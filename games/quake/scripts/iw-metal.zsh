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
downloads=$cache/downloads
jobs=${CMAKE_BUILD_PARALLEL_LEVEL:-4}
[[ $OSTYPE != darwin* ]] || jobs=${CMAKE_BUILD_PARALLEL_LEVEL:-$(sysctl -n hw.ncpu)}
archives=(
    SDL2 5f5993c530f084535c65a6879e9b26ad441169b3e25d789d83287040a9ca5165
    https://github.com/libsdl-org/SDL/releases/download/release-2.32.10/SDL2-2.32.10.tar.gz
    ogg 5c8253428e181840cd20d41f3ca16557a9cc04bad4a3d04cce84808677fa1061
    https://github.com/xiph/ogg/releases/download/v1.3.6/libogg-1.3.6.tar.xz
    vorbis b33cc4934322bcbf6efcbacf49e3ca01aadbea4114ec9589d1b1e9d20f72954b
    https://github.com/xiph/vorbis/releases/download/v1.3.7/libvorbis-1.3.7.tar.xz
    mpg123 e96ff1978a60511fa2e23c06bcd056d81f57e2a11de7d3dcbbaca71975fcb0ad
    https://www.mpg123.de/download/mpg123-1.34.1.tar.bz2
    flac f2c1c76592a82ffff8413ba3c4a1299b6c7ab06c734dee03fd88630485c2b920
    https://github.com/xiph/flac/releases/download/1.5.0/flac-1.5.0.tar.xz
    opus 6ffcb593207be92584df15b32466ed64bbec99109f007c82205f0194572411a1
    https://downloads.xiph.org/releases/opus/opus-1.6.1.tar.gz
    opusfile 118d8601c12dd6a44f52423e68ca9083cc9f2bfe72da7a8c1acb22a80ae3550b
    https://github.com/xiph/opusfile/releases/download/v0.12/opusfile-0.12.tar.gz
    xmp a25583aa3b031c78ba0b4e83387fa596fb05742622e60f60d1540ee2af79b8d9
    https://github.com/libxmp/libxmp/releases/download/libxmp-4.7.4/libxmp-4.7.4.tar.gz
)

zmodload -F zsh/stat b:zstat

die() { print -ru2 -- "iw-metal: $*"; exit 1; }

check_pin() { [[ $(git -C "$1" rev-parse "refs/tags/$tag^{commit}") == $pin ]] || die "Ironwail pin mismatch"; }

checkout() (
    local -a series=($patches/*.patch(N))
    [[ "${(j: :)${series[@]:t}}" == "0001-zone.patch 0002-renderer.patch 0003-profile.patch 0004-audio.patch 0005-addons.patch 0006-video.patch 0007-textures.patch 0008-world.patch 0009-visibility.patch 0010-lighting.patch 0011-sky.patch 0012-models.patch 0013-skeletons.patch 0014-skins.patch 0015-samples.patch 0016-interface.patch 0017-postprocess.patch 0018-campaigns.patch 0019-macos-input.patch" ]] || die "unexpected patch order"
    [[ $(shasum -a 256 <"$series[1]") == "75c085e4bb0f951553323e9566c3903b87e16b62d16f6787b3b410db915cc05b  -" &&
       $(shasum -a 256 <"$series[2]") == "cff19f5f449ba896c1f753ab547df7c6f02c8570d7c42a41faf09a88d3953f64  -" &&
       $(shasum -a 256 <"$series[3]") == "55dd03e05419239bd9cd9722698f61b019cbe2de4ecbc7af78e3369bf4b59ba0  -" &&
       $(shasum -a 256 <"$series[4]") == "980d9ded098479bef309126c39697a282f8c0a2eeee7f30cf3d42654f8622bf5  -" &&
       $(shasum -a 256 <"$series[5]") == "b10ece562666d6d5b9c8eba126eb824b7297bbe09308d77bbe5b6e108105e84b  -" &&
       $(shasum -a 256 <"$series[6]") == "195b92a08afe5eeabcf1908bc218ed8380816c48dbe6360001233e68b96e682a  -" &&
       $(shasum -a 256 <"$series[7]") == "27e48ca90b6dc11ca093457d26f8fed16787460122faf6522e68e9ddfc160f9d  -" &&
       $(shasum -a 256 <"$series[8]") == "c6480d5ab9f48700d1dce5b88e0f974303c4e720f8ce38b7f5d311aaf7219992  -" &&
       $(shasum -a 256 <"$series[9]") == "32736d4154237728ffe72cd412712e1fbc9d3fe78a080e58d8111eb8bdd85000  -" &&
       $(shasum -a 256 <"$series[10]") == "e5820bc9b55ee928f2ae0bad503b40b7753e8c1096a62d8b422030ac2de41d99  -" &&
       $(shasum -a 256 <"$series[11]") == "088ec90d85eaac00816884fa4a5ba48af33bf1a6ac07b0c351f29000ff7fb4bc  -" &&
       $(shasum -a 256 <"$series[12]") == "5fb5430b66aa843f9831196a9ee081b46601ccaaa3722648621fa3a3e68f47f4  -" &&
       $(shasum -a 256 <"$series[13]") == "c93648b08881c6ec998623206d553308087a9e616cf4a6d9be77e7c23eae4e65  -" &&
       $(shasum -a 256 <"$series[14]") == "cba2f69a4b73bb9ee54185a742222cd7c6d747a103fb9106a170f5272ca0acc0  -" &&
       $(shasum -a 256 <"$series[15]") == "1708584bfd7323c6422a9b4c2bdf479fe6082f99352354c3368b46fc2a6439fa  -" &&
       $(shasum -a 256 <"$series[16]") == "7482c8f3d621d2e8430d90649f02755c7ccbbaa7889e27974ac9bacdb2aa6647  -" &&
       $(shasum -a 256 <"$series[17]") == "bbc78457de6429e29b8992721688af1d57b23f1087935cf4d831b4f6271b156d  -" &&
       $(shasum -a 256 <"$series[18]") == "6a209eb6c2fc6a1d8dc566ab65b9ffec066beb32a8a289e5d2f9745e7db18a77  -" &&
       $(shasum -a 256 <"$series[19]") == "8f9f92b476550de5dbead78e289d2b67324247cb8f1c0f14b8da297afa7abf51  -" ]] || die "patch checksum mismatch"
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
    mkdir -p "$downloads" "$work"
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
    local name digest url archive state
    local -a file
    mkdir -p "$work/verified"
    for name digest url in $archives; do
        archive=$downloads/${url:t}
        if [[ ! -f $archive ]]; then
            curl -fsSL --retry 3 "$url" -o "$stage/${url:t}"
            [[ $(shasum -a 256 <"$stage/${url:t}") == "$digest  -" ]] || die "$name checksum mismatch"
            mv "$stage/${url:t}" "$archive"
        fi
        zstat -A file "$archive"
        state="$digest ${file[2]} ${file[8]} ${file[10]} ${file[11]}"
        [[ ! -f $work/verified/$name || $(<"$work/verified/$name") != "$state" ]] || continue
        [[ $(shasum -a 256 <"$archive") == "$digest  -" ]] || die "$name checksum mismatch"
        print -r -- "$state" >"$work/verified/$name"
    done
}

engine_notices() {
    local to=$build/licenses quake=$src/Quake
    rm -rf -- "$to"
    mkdir -p "$to"
    git --git-dir="$mirror" show "$pin:LICENSE.txt" >"$to/Ironwail-GPL-2.0.txt"
    sed -n '/^ \* Copyright 20/,/^ \* THE SOFTWARE\.$/{s/^ \* \{0,1\}//;p;}' "$quake/miniz.c" >"$to/miniz-MIT.txt"
    sed -n '/^ \* MIT License$/,/^ \* SOFTWARE\.$/{s/^ \* \{0,1\}//;p;}' "$quake/jsmn.h" >"$to/jsmn-MIT.txt"
    sed -n '/^ALTERNATIVE A - MIT License$/,/^SOFTWARE\.$/p' "$quake/stb_image.h" >"$to/stb-MIT.txt"
    sed -n '/^LodePNG version/,/^ *distribution\.$/p' "$quake/lodepng.c" >"$to/lodepng-zlib.txt"
    sed -n '/^ \* Copyright (c) 1998/,/ OF THIS SOFTWARE\.$/{s/^ \* \{0,1\}//;p;}' "$quake/strlcpy.c" >"$to/strlcpy-ISC.txt"
}

build_state() {
    local -a inputs=("$root"/iwmtl/**/*(.) "$patches"/*.patch "$root/scripts/iw-metal.zsh")
    local -a outputs=("$build"/(ironwail|*-test|*check|*.metallib|VERSION|build.ninja)(N.) "$build"/licenses/*(N.))
    {
        print -r -- "$pin $OSTYPE $build $downloads $(git -C "$root" rev-parse HEAD)"
        print -r -- "${CC:-} ${CXX:-} ${OBJC:-} ${CFLAGS:-} ${CXXFLAGS:-} ${OBJCFLAGS:-} ${LDFLAGS:-} ${SDKROOT:-} ${DEVELOPER_DIR:-}"
        cc --version
        cmake --version
        [[ $OSTYPE != darwin* ]] || xcrun --sdk macosx --show-sdk-build-version
        shasum -a 256 "${inputs[@]}" "${outputs[@]}"
    } | shasum -a 256
}

compile_client() {
    fetch
    if [[ -x $build/ironwail && -f $build/.state && $(<"$build/.state") == "$(build_state)" ]]; then
        print "Ironwail is up to date in $build"
        return
    fi
    engine_notices
    local launcher="" name digest url
    local -a pins=()
    for name digest url in $archives; do
        pins+=("-D${name}_ARCHIVE=$downloads/${url:t}" "-D${name}_DIGEST=$digest")
    done
    local -a platform=(-DSDL_STATIC=OFF -DSDL_SHARED=ON)
    if [[ $OSTYPE == darwin* ]]; then
        export MACOSX_DEPLOYMENT_TARGET=15.0
        platform=(-DSDL_STATIC=ON -DSDL_SHARED=OFF -DCMAKE_OSX_ARCHITECTURES=arm64
            -DCMAKE_OSX_DEPLOYMENT_TARGET=$MACOSX_DEPLOYMENT_TARGET)
    fi
    if whence -p ccache >/dev/null; then
        export CCACHE_DIR="$cache/ccache" CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-10G}"
        export CCACHE_BASEDIR="$root" CCACHE_NOHASHDIR=true
        launcher=ccache
    fi
    cmake -G Ninja -B "$build" -S "$root/iwmtl" -DIW_WORK="$work" \
        "${pins[@]}" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER_LAUNCHER="$launcher" -DCMAKE_OBJC_COMPILER_LAUNCHER="$launcher" \
        "${platform[@]}" -DSDL_TEST=OFF -DSDL_OPENGL=OFF -DSDL_OPENGLES=OFF \
        -DSDL_VULKAN=OFF -DSDL_METAL=ON -DSDL_X11=OFF -DSDL_WAYLAND=OFF -DSDL_KMSDRM=OFF
    cmake --build "$build" -j "$jobs"
    print -r -- "ironwail $tag (${pin[1,8]}), SDL2 ${${archives[3]:t:r:r}#SDL2-}, iwmtl $(git -C "$root" rev-parse --short HEAD)" >"$build/VERSION"
    build_state >"$build/.state"
}

owner() {
    local results=${IW_OWNER:-$root/work/owner.txt} name what line
    local -i pending=0
    if (( $# )); then
        [[ $# == 3 && $2 == (pass|fail) && -n $3 ]] || die "usage: iw-metal.zsh owner [<check> pass|fail <versions and notes>]"
        cut -d' ' -f1 "$root/iwmtl/owner.txt" | grep -Fxq -- "$1" || die "unknown owner check $1"
        mkdir -p "${results:h}"
        print -r -- "$1 $2 $(date +%F) ${3//[$'\n'|]/ }" >>"$results"
    fi
    print "### Owner checks\n| Check | Result | Details |\n|---|---|---|"
    while read -r name what; do
        line=$([[ ! -f $results ]] || sed -n "s/^$name //p" "$results" | tail -1)
        [[ $line == pass\ * ]] || pending+=1
        print -r -- "| $name | ${${line%% *}:-pending} | ${${line#* }:-$what} |"
    done <"$root/iwmtl/owner.txt"
    (( ! pending )) || { print "\n$pending owner checks have not passed."; return 1; }
}

verify() {
    local platform=linux here="null renderer (Linux)" other="GPU (macOS)" logs=$work/verify milestone on when probe group label
    local -a probes run rows
    local -i failed=0
    [[ $OSTYPE != darwin* ]] || { platform=macos; here="GPU (macOS)"; other="null renderer (Linux)"; }
    while read -r milestone on when probe group label; do
        [[ $on != $platform || $probe != iw-* ]] || probes+=($probe)
    done <"$root/scripts/q1-ci-probes.txt"
    mkdir -p "$logs"
    for probe in $probes quakeworld; do
        run=("$root/scripts/iw-metal.zsh" "${probe#iw-}")
        [[ $probe != quakeworld ]] || run=("$root/scripts/q1-metal.zsh" verify)
        SECONDS=0
        if zsh $run >"$logs/$probe.log" 2>&1 </dev/null; then
            rows+=("| $probe | pass | $SECONDS |")
        else
            rows+=("| $probe | FAIL, see $logs/$probe.log | $SECONDS |")
            failed+=1
        fi
        print -ru2 -- "$rows[-1]"
    done
    print "### Results on the $here\n| Check | Result | Seconds |\n|---|---|---|"
    print -rl -- $rows
    print "\n### Results on the $other\nNot run on this machine.\n"
    owner || true
    (( ! failed ))
}

case ${1:-} in
    fetch) fetch ;;
    build) compile_client ;;
    boot) python3 -B "$root/iwmtl/tests/boot.py" "$build" ;;
    profile) python3 -B "$root/iwmtl/tests/profile.py" "$build" ;;
    audio) python3 -B "$root/iwmtl/tests/audio.py" "$build" ;;
    addons) python3 -B "$root/iwmtl/tests/addons.py" "$build" ;;
    input) python3 -B "$root/iwmtl/tests/input.py" "$build" ;;
    video) python3 -B "$root/iwmtl/tests/video.py" "$build" ;;
    resources) python3 -B "$root/iwmtl/tests/resources.py" "$build" ;;
    world) python3 -B "$root/iwmtl/tests/world.py" "$build" ;;
    lights) python3 -B "$root/iwmtl/tests/lights.py" "$build" ;;
    cull) python3 -B "$root/iwmtl/tests/cull.py" "$build" ;;
    sky) python3 -B "$root/iwmtl/tests/sky.py" "$build" ;;
    models) python3 -B "$root/iwmtl/tests/models.py" "$build" ;;
    skeletons) python3 -B "$root/iwmtl/tests/skeletons.py" "$build" ;;
    blend) python3 -B "$root/iwmtl/tests/blend.py" "$build" ;;
    gui) python3 -B "$root/iwmtl/tests/gui.py" "$build" ;;
    post) python3 -B "$root/iwmtl/tests/post.py" "$build" ;;
    session) python3 -B "$root/iwmtl/tests/session.py" "$build" "${@:2}" ;;
    owner) owner "${@:2}" ;;
    verify) verify ;;
    shaders) python3 -B "$root/iwmtl/tests/shaders.py" "$build" ;;
    audit) python3 -B "$root/iwmtl/tests/audit.py" "$build" ;;
    licenses) python3 -B "$root/iwmtl/tests/licenses.py" "$build" ;;
    source) fetch; python3 -B "$root/iwmtl/tests/source.py" "$cache" ;;
    test) "$build/realloc-test"; "$build/record-test" ;;
    *) die "usage: iw-metal.zsh fetch|build|boot|profile|audio|addons|input|video|resources|world|cull|lights|sky|models|skeletons|blend|gui|post|session [app]|shaders|audit|licenses|source|test|verify|owner [<check> pass|fail <notes>]" ;;
esac
