SPARKLE_VERSION=2.10.0
SPARKLE_URL=https://github.com/sparkle-project/Sparkle/releases/download/$SPARKLE_VERSION/Sparkle-$SPARKLE_VERSION.tar.xz
SPARKLE_SHA256=c2bf58aa8387266ac179357b1415d6f2635f044da8be41042af32425dae6da0c

sparkle_ready() { [[ -d "$1/Sparkle.framework" && -f "$1/LICENSE" ]]; }

sparkle_unpack() {
  local dir=$1 archive=$2 own=$3 fetched="" sum
  if [[ ! -f "$archive" ]]; then
    [[ -z "${SPARKLE_ARCHIVE:-}" ]] || { print -u2 -r -- "SPARKLE_ARCHIVE is not a file: $archive"; return 1; }
    print -u2 -r -- "downloading Sparkle $SPARKLE_VERSION"
    fetched="$own/archive"
    curl -fsSL --retry 3 -o "$fetched" "$SPARKLE_URL" || { print -u2 -r -- "Sparkle does not download from $SPARKLE_URL"; return 1; }
  fi
  if command -v sha256sum >/dev/null 2>&1; then sum=$(sha256sum "${fetched:-$archive}" | cut -d' ' -f1); else sum=$(shasum -a 256 "${fetched:-$archive}" | cut -d' ' -f1); fi
  [[ "$sum" == "$SPARKLE_SHA256" ]] || { print -u2 -r -- "Sparkle's archive is not the pinned one: ${${fetched:+$SPARKLE_URL}:-$archive}"; return 1; }
  mkdir "$own/unpacked"
  tar -xJf "${fetched:-$archive}" -C "$own/unpacked" || { print -u2 -r -- "Sparkle's archive does not unpack"; return 1; }
  [[ -z "$fetched" ]] || mv -f "$fetched" "$archive" || return 1
  [[ ! -e "$dir" ]] || mv "$dir" "$own/broken" || return 1
  mv "$own/unpacked" "$dir"
}

sparkle_dir() {
  local cache=$1 dir="$1/sparkle-$SPARKLE_VERSION" own="" lock=""
  if ! sparkle_ready "$dir"; then
    mkdir -p "$cache" && : >>"$cache/.sparkle.lock" || return 1
    zmodload zsh/system && zsystem flock -f lock "$cache/.sparkle.lock" || { print -u2 -r -- "$cache cannot be locked"; return 1; }
    {
      if ! sparkle_ready "$dir"; then
        own=$(mktemp -d "$cache/.sparkle.XXXXXX") || return 1
        sparkle_unpack "$dir" "${SPARKLE_ARCHIVE:-$cache/Sparkle-$SPARKLE_VERSION.tar.xz}" "$own" || return 1
      fi
    } always {
      [[ -z "$own" ]] || rm -rf "$own"
      zsystem flock -u $lock
    }
  fi
  sparkle_ready "$dir" || { print -u2 -r -- "$dir is not Sparkle's archive"; return 1; }
  print -r -- "$dir"
}
