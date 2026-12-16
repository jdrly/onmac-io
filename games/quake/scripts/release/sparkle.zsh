# Sparkle, pinned, for the native games' apps (their first-start window's program hosts it; the
# release script signs their update feeds with its tools). Sourced, not run.
# The same pin as QL on Mac's app (app/build.zsh): bump the version and the sha256 together.
SPARKLE_VERSION=2.10.0
SPARKLE_URL=https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz
SPARKLE_SHA256=c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c

# sparkle_dir <cache folder>: prints the folder of the unpacked archive (Sparkle.framework, bin/
# with generate_keys and generate_appcast, LICENSE), downloaded by its pin if it is not there.
# SPARKLE_ARCHIVE=<file> names an archive that is already on this machine.
sparkle_dir() {
  local cache=$1 dir="$1/sparkle-$SPARKLE_VERSION" archive="${SPARKLE_ARCHIVE:-$1/Sparkle-$SPARKLE_VERSION.tar.xz}" sum
  if [[ ! -d "$dir/Sparkle.framework" ]]; then
    mkdir -p "$cache"
    if [[ ! -f "$archive" ]]; then
      print -u2 -r -- "downloading Sparkle $SPARKLE_VERSION"
      curl -fsSL --retry 3 -o "$archive.part" "$SPARKLE_URL" || { print -u2 -r -- "Sparkle does not download from $SPARKLE_URL"; return 1; }
      mv -f "$archive.part" "$archive"
    fi
    # (this is a build machine: sha256sum where there is one, else macOS's shasum)
    if command -v sha256sum >/dev/null 2>&1; then sum=$(sha256sum "$archive" | cut -d' ' -f1); else sum=$(shasum -a 256 "$archive" | cut -d' ' -f1); fi
    [[ "$sum" == "$SPARKLE_SHA256" ]] || { print -u2 -r -- "Sparkle's archive is not the pinned one: $archive"; return 1; }
    rm -rf "$dir.part"; mkdir -p "$dir.part"
    tar -xJf "$archive" -C "$dir.part" || { rm -rf "$dir.part"; print -u2 -r -- "Sparkle's archive does not unpack"; return 1; }
    rm -rf "$dir"; mv "$dir.part" "$dir"
  fi
  [[ -d "$dir/Sparkle.framework" && -f "$dir/LICENSE" ]] || { print -u2 -r -- "$dir is not Sparkle's archive"; return 1; }
  print -r -- "$dir"
}
