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
[[ $(uname -s) == Darwin && $(uname -m) == arm64 ]] || fail "requires an Apple Silicon Mac"
version=1.0.0
name="Quake Native"
identifier=cz.jandrly.quakenative
work=${QL_WORK:-$root/work}
out="$work/release/quake-native/$version"
identity=-
repo=example/quake-native
shared="${root:h}/shared"
if [[ $mode == --dry-run ]]; then
  out="$out-dry-run"
elif [[ $mode == --sign-only || $mode == --no-notarize ]]; then
  out="$out-${mode#--}"
fi
if [[ $mode != --dry-run ]]; then
  identity=${IDENTITY:?set IDENTITY to the approved Developer ID Application identity}
  [[ $identity == "Developer ID Application: "* ]] || fail "expected a Developer ID Application identity"
  repo=${Q1M_RELEASE_REPO:?set Q1M_RELEASE_REPO to the approved owner/repository}
  [[ $repo =~ '^[a-zA-Z0-9._-]+/[a-zA-Z0-9._-]+$' ]] || fail "invalid owner/repository"
  [[ -n $mode || -n ${NOTARY_PROFILE:-} ]] || fail "set NOTARY_PROFILE for notarization"
  git rev-parse --verify HEAD >/dev/null
  [[ -z $(git status --porcelain) ]] || fail "commit changes before signing"
fi
feed="https://github.com/$repo/releases/latest/download/appcast.xml"
prefix="https://github.com/$repo/releases/download/v$version/"
app="$out/$name.app"
dmg="$out/Quake-Native-$version.dmg"
source "$shared/scripts/sparkle.zsh"
sparkle=$(sparkle_dir "${root:h}/shared/.cache")
driver="$root/scripts/q1-metal.zsh"
"$driver" build
lock=${Q1M_BUILD_LOCK:-/tmp/quake-on-mac.build.lock}
mkdir "$lock" || fail "another build holds $lock"
trap 'rmdir "$lock"' EXIT
if pgrep -xi 'ioquakezero[.]arm64|ioquakelive[.]arm64|quakelive[.]exe|q2pro|ezquake|openq4|wine|wine64|wineserver'; then
  fail "a game or Wine is running"
fi
mkdir -p "$out"
tmp=$(mktemp -d "$out/.package.XXXXXXXX")
trap 'rm -rf "$tmp"; rmdir "$lock"' EXIT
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
fi
Q1M_BUILD_LOCK="$tmp/install.lock" Q1M_BUNDLE=app Q1M_APP="$app" Q1M_APP_VERSION="$version" \
  Q1M_BUNDLE_ID="$identifier" Q1M_BUNDLE_NAME="$name" Q1N_SWIFT6=1 Q1M_SPARKLE="$sparkle" \
  Q1M_SIGN_IDENTITY="$identity" Q1M_ENTITLEMENTS="$root/scripts/release/quake-native.entitlements.plist" \
  Q1M_FEED_URL="$feed" Q1M_ED_PUBLIC_KEY="$key" "$driver" install
BUNDLE_ID="$identifier" "$shared/scripts/check-bundle.zsh" "$app" release
plist="$app/Contents/Info.plist"
res="$app/Contents/Resources"
[[ $(plutil -extract CFBundleVersion raw "$plist") == "$version" &&
   $(plutil -extract SUPublicEDKey raw "$plist") == "$key" &&
   $(plutil -extract SUFeedURL raw "$plist") == "$feed" ]] || fail "wrong release metadata"
[[ $(otool -L "$app/Contents/MacOS/FirstStart") == *Sparkle.framework* ]] || fail "launcher has no updater"
grep -q '^daily .*--check-updates' "$res/launcher.conf"
grep -q '^window-if ' "$res/launcher.conf"
for license in ezQuake-GPL-2.0 applauncher-LGPL-2.1 SDL2-zlib Sparkle-LICENSE BarlowCondensed-OFL; do
  [[ -s "$res/Licenses/$license.txt" ]] || fail "missing $license"
done
art_files=("$res"/Art/*(N.:t))
[[ "${(j:,:)${(o)art_files}}" == "q1-background.jpg,q1-logo.png" ]] || fail "unexpected Art contents: ${art_files[*]:-none}"
codesign --verify --deep --strict "$app"
[[ $mode != --sign-only ]] || exit 0

mkdir "$tmp/image" "$tmp/feed"
ditto "$app" "$tmp/image/$name.app"
ln -s /Applications "$tmp/image/Applications"
image="$tmp/feed/${dmg:t}"
hdiutil create -quiet -volname "$name $version" -srcfolder "$tmp/image" -fs HFS+ -format ULMO "$image"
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
print -r -- "Quake Native $version brings native Apple silicon rendering, Steam depot import, online server discovery and local KTX bot matches." >"${image:r}.md"
"$sparkle/bin/generate_appcast" "${keyargs[@]}" --maximum-versions 1 --embed-release-notes --download-url-prefix "$prefix" "$tmp/feed"
cast="$tmp/feed/appcast.xml"
swift app/scripts/check-appcast.swift "$cast" "$tmp/feed" "$key"
grep -Fq "url=\"$prefix${dmg:t}\"" "$cast"
mv -f "$image" "$cast" "$out/"
print -r -- "Verified $dmg and $out/appcast.xml"
