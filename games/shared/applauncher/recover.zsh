#!/bin/zsh -f
set -euo pipefail
umask 077
export LC_ALL=C
root=${1:-}
[[ $root == /* && $root != / && $root == ${root:A} && -d $root && -O $root ]] || exit 65
cd -P -- "$root"
[[ -f .launcher-managed && ! -L .launcher-managed && -O .launcher-managed ]] || exit 65
case ${2:-} in
  reset) target=prefs.conf ;;
  repair)
    target=engine
    source=${3:-}
    digest=${4:-}
    [[ $source == /* && -f $source && ! -L $source ]] || exit 65
    [[ $#digest == 64 && $digest != *[^0-9a-f]* ]] || exit 64
    ;;
  *) exit 64 ;;
esac
[[ ! -L $target ]] || exit 65
if [[ -e $target || $2 == reset ]]; then
  [[ -f $target && -O $target ]] || exit 65
fi
stage=$(mktemp -d .recovery.XXXXXXXX)
trap 'rm -f "$stage/new"; rmdir "$stage" 2>/dev/null || true' EXIT
trap 'exit 130' INT TERM
if [[ $2 == repair ]]; then
  cp "$source" "$stage/new"
  actual=$(/usr/bin/shasum -a 256 "$stage/new")
  [[ ${actual%% *} == $digest ]] || { print -u2 '@error Engine verification failed'; exit 66; }
  chmod 700 "$stage/new"
fi
print -r -- '@ready'
IFS= read -r decision && [[ $decision == commit ]] || exit 130
if [[ $2 == reset ]]; then
  mv -f "$target" "$stage/$target"
else
  if [[ -f $target ]]; then cp -p "$target" "$stage/$target"; fi
  mv -f "$stage/new" "$target"
fi
if [[ -f "$stage/$target" ]]; then print -r -- "@backup $stage/$target"; fi
print -r -- '@done'
