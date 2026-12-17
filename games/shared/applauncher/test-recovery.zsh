#!/bin/zsh
set -euo pipefail
here=${0:A:h}
box=$(mktemp -d)
trap 'rm -rf "$box"' EXIT
export HOME=$box
mkdir "$box"/{Steam,folder,managed}
root=${box:A}/managed
cd "$root"
print old > engine
print settings > prefs.conf
print game > config.cfg
print save > slot.sav
print source > ../Steam/engine
print original > ../folder/prefs.conf
print replacement > ../payload
digest=$(/usr/bin/shasum -a 256 ../payload)
repair=(repair "${box:A}/payload" "${digest%% *}")
recover() { zsh -f "$here/recover.zsh" "$root" "$@"; }
reject() {
  local expected=$1 rc=0
  shift
  recover "$@" || rc=$?
  [[ $rc == $expected ]]
}
reject 65 reset <<< commit
touch .launcher-managed
reject 130 reset </dev/null
reject 130 reset <<< " commit "
reject 130 "${repair[@]}" <<< cancel
reject 66 repair "$repair[2]" "$(printf %064d 0)" <<< commit
[[ $(<engine) == old && $(<prefs.conf) == settings ]]
for target in engine prefs.conf; do
  mv "$target" old
  if [[ $target == engine ]]; then
    ln -s ../Steam/engine engine
    reject 65 "${repair[@]}" <<< commit
  else
    ln -s ../folder/prefs.conf prefs.conf
    reject 65 reset <<< commit
  fi
  rm "$target"
  mv old "$target"
done
recover "${repair[@]}" <<< commit
[[ -x engine && $(<engine) == replacement ]]
recover reset <<< commit
[[ ! -e prefs.conf ]]
backups=(.recovery.*/engine .recovery.*/prefs.conf)
[[ $#backups == 2 && $(<"$backups[1]") == old && $(<"$backups[2]") == settings ]]
[[ $(<config.cfg) == game && $(<slot.sav) == save ]]
[[ $(<../Steam/engine) == source && $(<../folder/prefs.conf) == original ]]
print 'Repair, reset, backups, cancellation, invalid payload and source protection passed'
