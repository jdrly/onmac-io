#!/bin/zsh -f
set -euo pipefail
umask 077
export LC_ALL=C
zmodload zsh/stat
digest=${2:-}
[[ $#digest == 64 && $digest != *[^0-9a-f]* ]] || exit 64
part=$digest.part
typeset -A info
[[ ! -L $part && ! -L $digest ]] || exit 65
if [[ -e $part ]]; then
  [[ -f $part && -O $part ]] && zstat -H info "$part" && (( info[nlink] == 1 )) || exit 65
fi
case ${1:-} in
  fetch)
    [[ ! -e $digest ]] || exit 65
    protocols=https
    if [[ ${APPLAUNCHER_ALLOW_LOOPBACK_HTTP:-} == 1 && ${3:-} == http://127.0.0.1:<->/* ]]; then protocols=http; fi
    exec /usr/bin/curl -q -gfsSL --proto "=$protocols" --proto-redir '=https' \
      --connect-timeout 20 --continue-at - --output "$part" -- "${3:?missing URL}"
    ;;
  verify)
    [[ -f $part && ! -e $digest ]] || exit 65
    actual=$(/usr/bin/shasum -a 256 "$part")
    [[ ${actual%% *} == $digest ]] || { print -u2 '@error Incomplete or invalid download'; exit 66; }
    mv "$part" "$digest"
    ;;
  discard)
    rm -f "$part"
    ;;
  *) exit 64 ;;
esac
