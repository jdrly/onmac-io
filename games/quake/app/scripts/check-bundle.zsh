#!/bin/zsh
# Looks at a built app bundle for what must not go out with a release:
#   - a folder of the machine it was built on in any of its files (the home folder, the checkout,
#     the work folder; BUNDLE_GUARD_EXTRA adds an extended regular expression of one's own)
#   - debug information in a program: a Mach-O file's debug map (it names every object file by
#     its path on the build machine, and `strings` does not show it), a Windows file's DWARF
#   - a build for trying things out: a folder of its own in the Info.plist (QOMTestRoot)
# Prints what it finds, one line each, and ends with 1 if there is anything.
#
#   app/scripts/check-bundle.zsh <App.app> [release]     "release" also wants the given bundle id:
#   BUNDLE_ID=cz.jandrly.qlonmac app/scripts/check-bundle.zsh <App.app> release
set -uo pipefail
app="${1:?usage: check-bundle.zsh <App.app> [release]}"
mode="${2:-}"
repo="${0:A:h:h:h}"
[[ -f "$app/Contents/Info.plist" ]] || { print -u2 "$app is not an app bundle"; exit 2; }
found=0
say() { print -r -- "$*"; found=1; }

# (each with its slash: a folder whose name only begins like the checkout's is another folder)
places=("$HOME/" "${repo:A}/")
[[ -z "${QL_WORK:-}" ]] || places+=("${QL_WORK:A}/")
# A build for trying things out has its folder in the Info.plist, and that folder is as a rule
# under the home folder: that is the one finding of the last lines here, not a second one. So
# the Info.plist is read without that key.
root=$(plutil -extract QOMTestRoot raw "$app/Contents/Info.plist" 2>/dev/null || true)
plain=""
if [[ -n "$root" ]]; then
  plain=$(mktemp "${TMPDIR:-/tmp}/check-bundle.XXXXXX")
  cp "$app/Contents/Info.plist" "$plain" && plutil -remove QOMTestRoot "$plain" >/dev/null 2>&1 || { rm -f "$plain"; plain=""; }
fi
for place in $places; do
  hits=("${(@f)$(cd "$app" && LC_ALL=C grep -r -a -l -F -- "$place" . 2>/dev/null)}"); hits=(${hits:#})
  for f in $hits; do
    file="$app/$f"
    [[ "$f" == ./Contents/Info.plist && -n "$plain" ]] && file="$plain"
    n=$(LC_ALL=C grep -a -c -F -- "$place" "$file" || true)
    (( n == 0 )) || say "names $place: ${f#./} ($n times)"
  done
done
[[ -z "$plain" ]] || rm -f "$plain"
if [[ -n "${BUNDLE_GUARD_EXTRA:-}" ]]; then
  hits=("${(@f)$(cd "$app" && LC_ALL=C grep -r -a -l -E -- "$BUNDLE_GUARD_EXTRA" . 2>/dev/null)}"); hits=(${hits:#})
  for f in $hits; do say "matches the extra pattern: ${f#./}"; done
fi

# every program in it: Mach-O by its magic number, a Windows file by "MZ"
while IFS= read -r f; do
  magic=$(od -An -tx1 -N4 "$f" 2>/dev/null | tr -d ' \n')
  case "$magic" in
    cffaedfe|cefaedfe|cafebabe|bebafeca)
      if command -v nm >/dev/null 2>&1; then
        n=$(nm -ap "$f" 2>/dev/null | grep -c ' OSO ' || true)
        (( n == 0 )) || say "not stripped (a debug map of $n object files): ${f#$app/}"
      fi ;;
    4d5a*)
      n=$(LC_ALL=C grep -a -c -F '.debug_info' "$f" || true)
      (( n == 0 )) || say "not stripped (DWARF debug sections): ${f#$app/}" ;;
  esac
done < <(find "$app" -type f)

[[ -z "$root" ]] || say "a build for trying things out: it keeps everything under $root"
if [[ "$mode" == release ]]; then
  id=$(plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist" 2>/dev/null || true)
  [[ -z "${BUNDLE_ID:-}" || "$id" == "$BUNDLE_ID" ]] || say "its bundle id is $id, not $BUNDLE_ID"
fi
(( found == 0 )) && print -r -- "nothing found in ${app:t}"
exit $found
