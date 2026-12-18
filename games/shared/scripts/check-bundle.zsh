#!/bin/zsh
set -uo pipefail
app="${1:?usage: check-bundle.zsh <App.app> [release]}"
mode="${2:-}"
repo="${0:A:h:h:h}"
[[ -f "$app/Contents/Info.plist" ]] || { print -u2 "$app is not an app bundle"; exit 2; }
found=0
say() { print -r -- "$*"; found=1; }

places=("$HOME/" "${repo:A}/")
[[ -z "${QL_WORK:-}" ]] || places+=("${QL_WORK:A}/")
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
