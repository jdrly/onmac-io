#!/bin/zsh
set -euo pipefail
[[ $ZSH_EVAL_CONTEXT == toplevel ]] || { print -ru2 "Run scripts/release/quake-native.zsh directly"; return 1; }

root=${0:A:h:h:h}
cd "$root"
fail() { print -ru2 -- "$*"; exit 1; }
mode=${1:-}
case "$mode" in
  --dry-run|--sign-only|--no-notarize|"") ;;
  *) fail "usage: $0 [--dry-run | --sign-only | --no-notarize]" ;;
esac
(( $# <= 1 )) || fail "expected at most one option"
version=1.1.0
previous=1.0.0
previous_bytes=6540942
previous_key="yfxY4ORQfPcQWUMIenGgR0JIBYcL3+Osi3BP4KmPAH8="
name="Quake Native"
identifier=cz.jandrly.quakenative
work=${QL_WORK:-$root/work}
out="$work/release/quake-native/$version"
identity=-
repo=${Q1M_RELEASE_REPO:-jdrly/onmac-io}
[[ $repo =~ '^[a-zA-Z0-9]([a-zA-Z0-9-]*[a-zA-Z0-9])?/[a-zA-Z0-9._-]+$' && $repo != */. && $repo != */.. ]] || fail "invalid owner/repository: $repo"
shared="${root:h}/shared"
entitlements="$root/scripts/release/quake-native.entitlements.plist"
notes="$root/release/release-notes/$version.md"
[[ -f "$entitlements" ]] || fail "missing entitlements: $entitlements"
python3 -B - "$entitlements" <<'PY' || fail "entitlements must be an empty plist dict: $entitlements"
import plistlib, sys
with open(sys.argv[1], "rb") as f:
    data = plistlib.load(f)
if not isinstance(data, dict) or data:
    sys.exit(1)
PY
[[ -s "$notes" ]] || fail "missing or empty release notes: $notes"
[[ "$(head -1 "$notes")" == *"$version"* ]] || fail "release notes first line does not mention $version: $notes"
if [[ $mode != --dry-run ]]; then
  [[ -z ${Q1M_PREBUILT:-} ]] || fail "Q1M_PREBUILT is only for --dry-run"
  zsh "$root/scripts/iw-metal.zsh" owner || fail "finish the owner checks before a release: zsh scripts/iw-metal.zsh owner"
fi
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail "requires an Apple Silicon Mac"
if [[ $mode == --dry-run ]]; then
  out="$out-dry-run"
elif [[ $mode == --sign-only || $mode == --no-notarize ]]; then
  out="$out-${mode#--}"
fi
if [[ $mode != --dry-run ]]; then
  identity=${IDENTITY:?set IDENTITY to the approved Developer ID Application identity}
  [[ $identity == "Developer ID Application: "* ]] || fail "expected a Developer ID Application identity"
  [[ -n $mode || -n ${NOTARY_PROFILE:-} ]] || fail "set NOTARY_PROFILE for notarization"
  git rev-parse --verify HEAD >/dev/null
  [[ -z $(git status --porcelain) ]] || fail "commit changes before signing"
fi
feed="https://quake1.onmac.io/appcast.xml"
prefix="https://github.com/$repo/releases/download/quake1-v$version/"
app="$out/$name.app"
dmg="$out/Quake-Native-$version.dmg"
source "$shared/scripts/sparkle.zsh"
sparkle=$(sparkle_dir "$shared/.cache")
driver="$root/scripts/q1-metal.zsh"
unset Q1M_WINDOW Q1M_FPS Q1M_SPACE
if [[ -n ${Q1M_PREBUILT:-} ]]; then
  export Q1M_FIRSTSTART="$root/app/.build"
else
  unset Q1M_FIRSTSTART
  "$driver" build
fi
lock=${Q1M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}
mkdir "$lock" || fail "another build holds $lock"
trap 'rmdir "$lock"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if pgrep -xi 'ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|ironwail|q1-sp|openq4|wine|wine64|wineserver' >/dev/null; then
  fail "a game or Wine is running"
fi
mkdir -p "$out"
tmp=$(mktemp -d "$out/.package.XXXXXXXX")
mount="$tmp/mount"
trap 'hdiutil detach -quiet -force "$mount" 2>/dev/null || true; rm -rf "$tmp" || true; rmdir "$lock"' EXIT
keyargs=()
if [[ $mode == --dry-run ]]; then
  key=$(swift -e '
    import CryptoKit
    import Foundation
    let key = Curve25519.Signing.PrivateKey()
    try key.rawRepresentation.base64EncodedString().write(toFile: CommandLine.arguments[1], atomically: true, encoding: .utf8)
    print(key.publicKey.rawRepresentation.base64EncodedString())
  ' "$tmp/key")
  keyargs=(--ed-key-file "$tmp/key")
else
  key=$("$sparkle/bin/generate_keys" -p)
  [[ "$key" == "$previous_key" ]] || fail "installed copies of $previous would refuse updates signed with this Sparkle key"
fi
Q1M_BUILD_LOCK="$tmp/install.lock" Q1M_BUNDLE=app Q1M_APP="$app" Q1M_APP_VERSION="$version" \
  Q1M_BUNDLE_ID="$identifier" Q1M_BUNDLE_NAME="$name" Q1N_SWIFT6=1 Q1M_SPARKLE="$sparkle" \
  Q1M_SIGN_IDENTITY="$identity" Q1M_ENTITLEMENTS="$entitlements" \
  Q1M_FEED_URL="$feed" Q1M_ED_PUBLIC_KEY="$key" "$driver" install
BUNDLE_ID="$identifier" QL_WORK="$work" "$shared/scripts/check-bundle.zsh" "$app" release
plist="$app/Contents/Info.plist"
res="$app/Contents/Resources"
[[ $(plutil -extract CFBundleShortVersionString raw "$plist") == "$version" &&
   $(plutil -extract CFBundleVersion raw "$plist") == "$version" &&
   $(plutil -extract CFBundleIdentifier raw "$plist") == "$identifier" &&
   $(plutil -extract CFBundleName raw "$plist") == "$name" &&
   $(plutil -extract LSMinimumSystemVersion raw "$plist") == "15.0" &&
   $(plutil -extract SUPublicEDKey raw "$plist") == "$key" &&
   $(plutil -extract SUFeedURL raw "$plist") == "$feed" ]] || fail "wrong release metadata"
[[ -d "$app/Contents/Frameworks/Sparkle.framework" ]] || fail "missing Sparkle.framework"
[[ $(otool -L "$app/Contents/MacOS/FirstStart") == *Sparkle.framework* ]] || fail "launcher has no updater"
grep -q '^daily .*--check-updates' "$res/launcher.conf" || fail "launcher.conf missing daily update check"
grep -q '^window-if ' "$res/launcher.conf" || fail "launcher.conf missing window-if"
for profile in qw sp; do
  grep -q '^before .*|daily-check|' "$res/launcher-$profile.conf" || fail "launcher-$profile.conf missing daily update check"
done
grep -qx 'game=quake-metal' "$res/first-start.conf" && grep -qx 'script=scripts/q1-metal.zsh' "$res/first-start.conf" || fail "wrong first-start.conf"
for license in ezQuake-GPL-2.0 Ironwail-GPL-2.0 applauncher-LGPL-2.1 launcher-kit-MIT SDL2-zlib Sparkle-LICENSE BarlowCondensed-OFL; do
  [[ -s "$res/Licenses/$license.txt" ]] || fail "missing $license"
done
[[ -s "$res/Licenses/README.txt" ]] || fail "missing Licenses/README.txt"
art_files=("$res"/Art/*(N.:t))
[[ "${(j:,:)${(@o)art_files}}" == "q1-background.jpg,q1-logo.png" ]] || fail "unexpected Art contents: ${art_files[*]:-none}"
codesign --verify --deep --strict "$app"
owned=(
  Frameworks/Sparkle.framework/Versions/B/{Autoupdate,Sparkle,Updater.app/Contents/MacOS/Updater}
  Helpers/q1-sp MacOS/{FirstStart,ezquake,ironwail,launch}
)
owned=("$app/Contents/"${^owned})
code=$(find "$app" -type f -exec file -h {} + | sed -n 's/: *Mach-O.*//p' | LC_ALL=C sort)
[[ "$code" == "${(F)owned}" ]] || fail "unexpected Mach-O files: $code"
for bin in $owned "$app"; do
  rel="${bin#$app}"; rel="${rel#/}"; rel="${rel:-$name.app}"
  ent_xml=$(codesign -d --entitlements - --xml "$bin" 2>/dev/null) || fail "codesign -d failed on $rel"
  if [[ -n "$ent_xml" ]]; then
    python3 -B - "$ent_xml" "$rel" <<'PY' || fail "unexpected entitlements on $rel"
import plistlib, sys
raw = sys.argv[1].encode("utf-8")
rel = sys.argv[2]
start = raw.find(b"<?xml")
if start < 0:
    start = raw.find(b"<plist")
if start < 0:
    sys.exit(f"unreadable entitlements output for {rel}")
data = plistlib.loads(raw[start:])
if data:
    sys.exit(f"{rel} must have empty entitlements, got: {data!r}")
PY
  fi
done
[[ $mode != --sign-only ]] || exit 0

mkdir "$tmp/image" "$tmp/feed" "$mount"
ditto "$app" "$tmp/image/$name.app"
ln -s /Applications "$tmp/image/Applications"
image="$tmp/feed/${dmg:t}"
for try in 1 2 3; do
  ! hdiutil create -ov -volname "$name $version" -srcfolder "$tmp/image" -fs HFS+ -format ULMO "$image" >/dev/null || break
  (( try < 3 )) || fail "hdiutil could not create ${image:t}"
  sleep 5
done
if [[ $mode != --dry-run ]]; then
  codesign --force --timestamp --sign "$identity" "$image"
fi
if [[ -z $mode ]]; then
  result=$(xcrun notarytool submit "$image" --keychain-profile "$NOTARY_PROFILE" --wait --output-format json)
  [[ $(plutil -extract status raw - <<<"$result") == Accepted ]] || fail "notarization failed: $result"
  xcrun stapler staple "$image"
  xcrun stapler validate "$image"
  spctl --assess --type open --context context:primary-signature "$image"
  spctl --assess --type execute "$app"
fi
hdiutil attach -nobrowse -readonly -mountpoint "$mount" "$image" >/dev/null
contents=("$mount"/*(N:t))
[[ "${(j:,:)contents}" == "Applications,$name.app" && $(readlink "$mount/Applications") == /Applications ]] || fail "unexpected files in ${image:t}: ${(j:, :)contents}"
diff -r "$app" "$mount/$name.app" || fail "${image:t} does not hold the audited app"
Q1M_BUNDLE=app "$driver" check "$mount/$name.app"
hdiutil detach -force "$mount" >/dev/null
cp "$notes" "${image:r}.md"
"$sparkle/bin/generate_appcast" "${keyargs[@]}" --maximum-versions 1 --embed-release-notes --download-url-prefix "$prefix" "$tmp/feed"
cast="$tmp/feed/appcast.xml"
xmllint --noout "$cast"
swift "$shared/scripts/check-appcast.swift" "$cast" "$tmp/feed" "$key"
python3 -B "$root/scripts/release/check-feed.py" "$cast" "$image" "$notes" "$version" "$prefix"
mv -f "$image" "$cast" "$out/"
bytes=$(stat -f%z "$dmg")
print -r -- "Size: $bytes bytes, $(( bytes * 100 / previous_bytes ))% of $previous ($previous_bytes bytes)"
print -r -- "Verified $dmg and $out/appcast.xml"
