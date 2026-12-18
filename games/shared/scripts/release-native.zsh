#!/bin/zsh
set -euo pipefail
SHARED="${0:A:h:h}"
ROOT="${RELEASE_ROOT:-$PWD}"
cd "$ROOT"
fail() { print -u2 -r -- "$*"; exit 1; }
say() { print -r -- "[release] $*"; }
release_valid_feed_url() {
  local feed=$1 repo=$2 prefix=${3:-v}
  if [[ "$prefix" == v ]]; then
    [[ "$feed" == "https://github.com/$repo/releases/latest/download/appcast.xml" ]]
    return
  fi
  local subdomain=""
  [[ "$prefix" == *-v ]] || return 1
  subdomain="${prefix%-v}"
  [[ "$subdomain" =~ '^[a-z0-9]([a-z0-9-]*[a-z0-9])?$' ]] || return 1
  [[ "$feed" == "https://${subdomain}.onmac.io/appcast.xml" ]]
}
release_tag_name() {
  print -r -- "${1}${2}"
}
release_url_prefix() {
  print -r -- "https://github.com/$1/releases/download/$(release_tag_name "$2" "$3")/"
}
release_latest_for_prefix() {
  local repo=$1 prefix=$2 releases_json
  releases_json=$(gh release list --repo "$repo" --limit 1000 --json tagName,isDraft,isPrerelease) || return 1
  python3 -B -c '
import json, re, sys

prefix = sys.argv[1]
releases = json.load(sys.stdin)
pattern = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
best = None
for rel in releases:
    if rel.get("isDraft") or rel.get("isPrerelease"):
        continue
    tag = rel.get("tagName") or ""
    if not tag.startswith(prefix):
        continue
    m = pattern.match(tag[len(prefix):])
    if not m:
        continue
    ver = tuple(int(part) for part in m.groups())
    if best is None or ver > best[0]:
        best = (ver, tag)
if best is not None:
    print(best[1])
' "$prefix" <<<"$releases_json"
}
release_version_newer() {
  local latest_tag=$1 prefix=$2 version=$3
  [[ -n "$latest_tag" ]] || return 0
  python3 -B - "$latest_tag" "$prefix" "$version" <<'PY'
import re, sys

latest_tag, prefix, version = sys.argv[1:4]
if not latest_tag.startswith(prefix):
    sys.exit(1)
latest_ver = latest_tag[len(prefix):]
pattern = re.compile(r"^(\d+)\.(\d+)\.(\d+)$")
m_latest = pattern.match(latest_ver)
m_cur = pattern.match(version)
if not m_latest or not m_cur:
    sys.exit(1)
ver_latest = tuple(int(part) for part in m_latest.groups())
ver_cur = tuple(int(part) for part in m_cur.groups())
sys.exit(0 if ver_cur > ver_latest else 1)
PY
}
GAME="${1:-}" MODE="${2:-}"
games=("$ROOT"/scripts/release/*.zsh(N:t:r)); games=(${games:#sparkle})
[[ -n "$GAME" && "$GAME" != sparkle && -f "$ROOT/scripts/release/$GAME.zsh" ]] ||
  fail "usage: release-native.zsh <game> [build | --sign-only | --no-notarize | --draft]   (games: $games)"
case "$MODE" in ""|build|--sign-only|--no-notarize|--draft) ;; *) fail "unknown option: $MODE" ;; esac
(( $# <= 2 )) || fail "a game and one option at most"
[[ "$MODE" != --draft || "${QUAKE_ON_MAC_PUBLISH:-}" == 1 ]] ||
  fail "--draft creates a GitHub release. Set QUAKE_ON_MAC_PUBLISH=1 to do that."

NEEDS_COMPONENTS=1
ENTITLEMENTS="$SHARED/scripts/entitlements.plist"
ENTITLEMENTS_MACHO=()
ENTITLEMENTS_APP=1
TAG_PREFIX=""
source "$ROOT/scripts/release/$GAME.zsh"
TAG_PREFIX="${TAG_PREFIX:-v}"
source "$SHARED/scripts/sparkle.zsh"
for name in REPO APP_NAME BUNDLE_ID APP_VERSION FEED_URL NOTES; do
  [[ -n "${(P)name:-}" ]] || fail "scripts/release/$GAME.zsh does not say $name"
done
for name in release_build release_commit release_macho release_check; do
  (( $+functions[$name] )) || fail "scripts/release/$GAME.zsh has no $name"
done
[[ "$APP_VERSION" == <->.<->.<-> ]] || fail "APP_VERSION is not a version: $APP_VERSION"
[[ "$TAG_PREFIX" =~ '^[A-Za-z0-9][A-Za-z0-9._-]*$' ]] || fail "TAG_PREFIX is invalid: $TAG_PREFIX"
release_valid_feed_url "$FEED_URL" "$REPO" "$TAG_PREFIX" ||
  fail "the feed ($FEED_URL) does not match $REPO and TAG_PREFIX=$TAG_PREFIX: installs would read another place"

WORK="${QL_WORK:-$ROOT/work}"
BASE="$WORK/release/$GAME"
DASHED="${APP_NAME// /-}"
SRC="$BASE/dist/$APP_NAME.app"
OUT="$BASE/$APP_VERSION"
APP="$OUT/$APP_NAME.app"
DMG="$OUT/$DASHED-$APP_VERSION.dmg"
URL_PREFIX=$(release_url_prefix "$REPO" "$TAG_PREFIX" "$APP_VERSION")
[[ "$NOTES" == /* ]] || NOTES="$ROOT/$NOTES"
[[ "$ENTITLEMENTS" == /* ]] || ENTITLEMENTS="$ROOT/$ENTITLEMENTS"

[[ -s "$NOTES" ]] || fail "no release notes: $NOTES"
[[ "$(head -1 "$NOTES")" == *"$APP_VERSION"* ]] || fail "the release notes' first line does not name $APP_VERSION: $NOTES"
[[ -f "$ENTITLEMENTS" ]] || fail "no entitlements file: $ENTITLEMENTS"

[[ "$(uname -s)" == Darwin && "$(uname -m)" == arm64 ]] || fail "this runs on an Apple Silicon Mac"

sparkle=$(sparkle_dir "$SHARED/.cache") || fail "Sparkle is not there"
SPARKLE_BIN="$sparkle/bin"

if [[ "$MODE" == build ]]; then
  if (( NEEDS_COMPONENTS )); then
    [[ -n "${RELEASE_COMPONENTS:-}" && -f "$RELEASE_COMPONENTS/STAMP" && -f "$RELEASE_COMPONENTS/SERIAL" ]] ||
      fail "RELEASE_COMPONENTS is not a staged set of the engine's components (STAMP, SERIAL): '${RELEASE_COMPONENTS:-}'"
  fi
  feed="$FEED_URL" key="${ED_PUBLIC_KEY:-}"
  if [[ "${RELEASE_NO_FEED:-}" == 1 ]]; then
    feed="" key=""
    say "building $APP_NAME $APP_VERSION WITHOUT a feed (RELEASE_NO_FEED): it cannot be released"
  else
    [[ -n "$key" ]] || key=$("$SPARKLE_BIN/generate_keys" -p) || fail "the keychain has no Sparkle key (generate_keys -p); ED_PUBLIC_KEY names one"
    say "building $APP_NAME $APP_VERSION with the feed $feed"
  fi
  rm -rf "$SRC"
  mkdir -p "${SRC:h}"
  # (the game's own build keeps Sparkle's archive in its work folder; it is the same pin)
  release_build "$SRC" "$BASE/work" "$feed" "$key"
  [[ -f "$SRC/Contents/Info.plist" ]] || fail "the build made no $SRC"
  say "built $SRC ($(du -sh "$SRC" | cut -f1)), from $(release_commit "$SRC")"
  exit 0
fi

[[ -d "$SRC" ]] || fail "no $SRC: scripts/release-native.zsh $GAME build"
plist="$SRC/Contents/Info.plist"
VERSION=$(plutil -extract CFBundleShortVersionString raw "$plist")
[[ "$VERSION" == "$APP_VERSION" ]] || fail "the built app is $VERSION and scripts/release/$GAME.zsh says $APP_VERSION: build again"
RELEASE_TAG=$(release_tag_name "$TAG_PREFIX" "$VERSION")
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == "$VERSION" ]] || fail "the built app's CFBundleVersion is not $VERSION: Sparkle compares that one"
[[ "$(plutil -extract CFBundleName raw "$plist")" == "$APP_NAME" ]] || fail "the built app is not named $APP_NAME"
[[ "$(plutil -extract LSMinimumSystemVersion raw "$plist")" == "$MACOS_MIN" ]] || fail "expected LSMinimumSystemVersion $MACOS_MIN, rebuild the app"
IDENTITY="${IDENTITY:-$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: [^"]*\)".*/\1/p' | head -1)}"
[[ -n "$IDENTITY" ]] || fail "no Developer ID Application identity in the keychain"

# What must not go out. Looked for in the built bundle, before anything is signed: the public
# tree's guard reads the source only.
say "looking through the bundle"
BUNDLE_ID="$BUNDLE_ID" QL_WORK="$WORK" "$SHARED/scripts/check-bundle.zsh" "$SRC" release ||
  fail "the bundle has what must not go out (above): fix it and build again"
wrong=$(release_check "$SRC")
[[ -z "$wrong" ]] || fail "the bundle is not the app's as it should be:"$'\n'"$wrong"
for f in ${LICENSES:-}; do
  [[ -s "$SRC/Contents/Resources/Licenses/$f" ]] || fail "the bundle carries no licence text Licenses/$f"
done
[[ -n "${LICENSES:-}" ]] || fail "scripts/release/$GAME.zsh names no licences the bundle must carry"
macho=("${(@f)$(release_macho "$SRC")}"); macho=(${macho:#})
(( $#macho )) || fail "scripts/release/$GAME.zsh names no programs to sign"
for f in $macho; do [[ -f "$SRC/$f" ]] || fail "the bundle has no $f"; done
for f in $ENTITLEMENTS_MACHO; do
  (( ${macho[(Ie)$f]} )) || fail "ENTITLEMENTS_MACHO names a file not in release_macho: $f"
done
main="Contents/MacOS/$(plutil -extract CFBundleExecutable raw "$plist")"
while IFS= read -r f; do
  rel=${f#$SRC/}
  if [[ "$rel" == Contents/Frameworks/Sparkle.framework/* || "$rel" == "$main" ]]; then continue; fi
  case "$(od -An -tx1 -N4 "$f" 2>/dev/null | tr -d ' \n')" in
    cffaedfe|cefaedfe|cafebabe|bebafeca) (( ${macho[(Ie)$rel]} )) || fail "a program nobody would sign: $rel (scripts/release/$GAME.zsh, release_macho)" ;;
  esac
done < <(find "$SRC" -type f)

built=$(release_commit "$SRC")
[[ -n "$built" ]] || fail "the app does not say which commit it was built from"
fw="$SRC/Contents/Frameworks/Sparkle.framework"
if [[ "$MODE" != --sign-only ]]; then
  key=$(plutil -extract SUPublicEDKey raw "$plist" 2>/dev/null || true)
  feed=$(plutil -extract SUFeedURL raw "$plist" 2>/dev/null || true)
  [[ -n "$key" && -n "$feed" ]] || fail "updates are off in this build (RELEASE_NO_FEED): build again, or use --sign-only"
  [[ "$feed" == "$FEED_URL" ]] || fail "the app reads $feed and the release's feed is $FEED_URL"
  # Something in the app has to read the feed: a feed in the Info.plist that no program of the
  # bundle asks would be dead in every install of this version, for good. (Looked at before the
  # keychain is: what the bundle alone can say comes first.)
  [[ -d "$fw" ]] || fail "the app has no Sparkle.framework"
  found=0
  for f in $macho "$main"; do
    # (no grep -q behind a pipe: it ends at its first match and the program before it dies of that)
    [[ -z "$(otool -L "$SRC/$f" 2>/dev/null | grep 'Sparkle.framework' || true)" ]] || found=1
  done
  (( found )) || fail "no program of the app links Sparkle: its feed would never be read (the first-start window hosts the updates)"
  grep -q -E '^daily .*--check-updates' "$SRC/Contents/Resources/launcher.conf" && grep -q -E '^window-if ' "$SRC/Contents/Resources/launcher.conf" ||
    fail "the app's launcher.conf has no update check (daily, window-if): nobody would ever be offered an update"
  # the key the app trusts must be the public half of the key the feed is signed with
  mine=$("$SPARKLE_BIN/generate_keys" -p)
  [[ "$mine" == "$key" ]] || fail "the app's SUPublicEDKey is not the keychain's Sparkle key ($mine)"
fi
if [[ -z "$MODE" || "$MODE" == --draft ]]; then
  [[ -n "${NOTARY_PROFILE:-}" ]] || fail "NOTARY_PROFILE is not set (a notarytool keychain profile)"
  [[ "$built" != *"with changes"* ]] || fail "the app was built from a checkout with changes: commit, then build again"
fi
if [[ "$MODE" == --draft ]]; then
  gh auth status >/dev/null 2>&1 || fail "gh is not logged in"
  ! gh release view "$RELEASE_TAG" --repo "$REPO" >/dev/null 2>&1 || fail "release $RELEASE_TAG already exists"
  head=$(git -C "$ROOT" rev-parse HEAD)
  [[ "$built" == "$head" && -z "$(git -C "$ROOT" status --porcelain)" ]] ||
    fail "the app was not built from HEAD $head as committed (its VERSION: $built)"
  [[ "$(git -C "$ROOT" remote get-url origin)" == *"$REPO"* ]] || fail "origin is not $REPO: the tag would name a commit that repository does not have"
  git -C "$ROOT" fetch -q origin main
  git -C "$ROOT" merge-base --is-ancestor "$head" origin/main || fail "$head is not on origin/main: push it first"
  if tag=$(gh api "repos/$REPO/git/ref/tags/$RELEASE_TAG" 2>&1); then fail "tag $RELEASE_TAG already exists"
  elif [[ "$tag" != *"HTTP 404"* ]]; then fail "could not ask GitHub for the tag $RELEASE_TAG: $tag"; fi
  # a later version than the one that is out, if one is
  latest=$(release_latest_for_prefix "$REPO" "$TAG_PREFIX") || fail "could not list releases for $REPO"
  release_version_newer "$latest" "$TAG_PREFIX" "$VERSION" ||
    fail "version $VERSION is not newer than the released $latest: installs would not update to it"
fi

sign() { codesign --force --timestamp --options runtime --sign "$IDENTITY" "$@"; }

# Submits $1 and asks Apple until it is processed (through network errors, up to an hour);
# prints Apple's log and fails unless it was accepted.
notarize() {
  local id state="" deadline=$(( SECONDS + 3600 ))
  id=$(xcrun notarytool submit "$1" --keychain-profile "$NOTARY_PROFILE" --output-format json | plutil -extract id raw -)
  print -r -- "  submission $id"
  while (( SECONDS < deadline )); do
    state=$(xcrun notarytool info "$id" --keychain-profile "$NOTARY_PROFILE" --output-format json 2>/dev/null |
      plutil -extract status raw - 2>/dev/null || true)
    case "$state" in Accepted|Invalid|Rejected) break ;; esac
    sleep 20
  done
  print -r -- "  status: ${state:-unknown}"
  [[ "$state" == Accepted ]] || { xcrun notarytool log "$id" --keychain-profile "$NOTARY_PROFILE" >&2 || true; exit 1; }
}

say "$VERSION: copying the app"
rm -rf "$OUT"
mkdir -p "$OUT"
ditto "$SRC" "$APP"
xattr -cr "$APP"

say "signing as $IDENTITY"
for f in $macho; do
  if (( ${ENTITLEMENTS_MACHO[(Ie)$f]} )); then
    sign --entitlements "$ENTITLEMENTS" "$APP/$f"
  else
    sign "$APP/$f"
  fi
done
fw="$APP/Contents/Frameworks/Sparkle.framework"
if [[ -d "$fw" ]]; then
  sign "$fw/Versions/B/Autoupdate"
  sign "$fw/Versions/B/Updater.app"
  sign "$fw"
fi
if (( $+functions[release_sign_extra] )); then
  release_sign_extra "$APP" "$IDENTITY"
fi
if (( ENTITLEMENTS_APP )); then
  sign --entitlements "$ENTITLEMENTS" "$APP"
else
  sign "$APP"
fi
codesign --verify --strict --deep "$APP"
if (( $+functions[release_verify_signed] )); then
  release_verify_signed "$APP"
fi
say "signature verified: $(codesign -dvv "$APP" 2>&1 | sed -n 's/^Authority=\(Developer ID Application.*\)/\1/p')"
[[ "$MODE" != --sign-only ]] || { say "$APP is signed; nothing else was done"; exit 0; }

say "building the disk image"
stage="$OUT/dmg"
mkdir -p "$stage"
ditto "$APP" "$stage/$APP_NAME.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "$APP_NAME $VERSION" -srcfolder "$stage" -fs HFS+ -format ULMO "$DMG"
rm -rf "$stage"
codesign --force --timestamp --sign "$IDENTITY" "$DMG"
if [[ "$MODE" == --no-notarize ]]; then
  say "not notarized (--no-notarize)"
else
  say "notarizing the disk image"
  notarize "$DMG"
  xcrun stapler staple "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
  spctl --assess --type execute --verbose=2 "$APP"
fi

# The feed: one item, this version, the notes inside it. generate_appcast signs the disk image
# with the keychain's EdDSA key. It runs on a folder of its own, so that it finds this disk image
# and nothing else.
say "building the update feed"
feedir="$OUT/feed"
rm -rf "$feedir"
mkdir -p "$feedir"
cp -c "$DMG" "$feedir/"
cp "$NOTES" "$feedir/$DASHED-$VERSION.md"
"$SPARKLE_BIN/generate_appcast" --maximum-versions 1 --embed-release-notes --download-url-prefix "$URL_PREFIX" "$feedir"
cp "$feedir/appcast.xml" "$OUT/appcast.xml"
rm -rf "$feedir"
xmllint --noout "$OUT/appcast.xml"
# as Sparkle will: the length and the EdDSA signature against the app's public key
say "checking the update feed"
swift "$SHARED/scripts/check-appcast.swift" "$OUT/appcast.xml" "$OUT" "$key"
grep -q "url=\"$URL_PREFIX${DMG:t}\"" "$OUT/appcast.xml" || fail "the feed does not point at $URL_PREFIX${DMG:t}"

if [[ "$MODE" != --draft ]]; then
  say "$DMG ($(du -h "$DMG" | cut -f1)) and $OUT/appcast.xml; no GitHub release"
  exit 0
fi
say "creating the draft GitHub release $RELEASE_TAG on $head"
gh release create "$RELEASE_TAG" --repo "$REPO" --draft --target "$head" --title "$APP_NAME $VERSION" \
  --notes-file "$NOTES" "$DMG" "$OUT/appcast.xml"
if [[ "$FEED_URL" == "https://github.com/$REPO/releases/latest/download/appcast.xml" ]]; then
  say "draft $RELEASE_TAG created with $DMG ($(du -h "$DMG" | cut -f1)) and the feed; publishing it makes the update live"
else
  say "draft $RELEASE_TAG created with $DMG ($(du -h "$DMG" | cut -f1)) and the feed; publish it and verify $FEED_URL serves the new appcast.xml before announcing"
fi
