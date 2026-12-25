#!/bin/zsh
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { print -u2 "Run the Swift 6 tests on a Mac"; exit 1; }
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
kit="${0:A:h:h}"
tag="${1:-kit-v0.0.0-dev}"
out="${2:-$PWD}"
out="${out:A}"
[[ "$tag" =~ '^kit-v[0-9][0-9A-Za-z.+-]*$' ]] || { print -u2 "Invalid kit tag: $tag"; exit 1; }
name="onmac-kit-${tag#kit-v}"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
cd "$kit"
python3 scripts/tokens.py check
commit=$(git rev-parse HEAD)
python3 - "$build" "$name" "$tag" "$commit" <<'PY'
import hashlib
import io
from pathlib import Path
import sys
import tarfile

build, name, tag, commit = sys.argv[1:]
sources = """
AppPlace Backend Controls Rows Theme Tokens Window
LauncherProfile LauncherShell LauncherStage LauncherDrawer LauncherSettings
LauncherCommunity LauncherLegal LauncherReleases LauncherReleaseClient
""".split()
paths = [
    "LICENSE", "tokens.json", "scripts/tokens.py", "launcher-sources.list", "standalone-base-sources.list",
    "Resources/Fonts/BarlowCondensed-Bold.ttf", "Resources/Fonts/BarlowCondensed-OFL.txt",
] + [f"Sources/{source}.swift" for source in sources]

files = {"VERSION": f"{tag}\n{commit}\n".encode()}
for path in paths:
    if Path(path).resolve() != Path.cwd() / path:
        sys.exit(f"Refusing symlink: {path}")
    files[path] = Path(path).read_bytes()

listed = (files["standalone-base-sources.list"] + files["launcher-sources.list"]).decode().splitlines()
if listed != [f"{source}.swift" for source in sources]:
    sys.exit("Standalone source lists disagree with the release allowlist")

files["MANIFEST.sha256"] = "".join(
    f"{hashlib.sha256(data).hexdigest()}  {path}\n" for path, data in sorted(files.items())
).encode()
with tarfile.open(Path(build) / f"{name}.tar.xz", "w:xz", format=tarfile.USTAR_FORMAT) as archive:
    for path, data in sorted(files.items()):
        member = tarfile.TarInfo(f"{name}/{path}")
        member.size = len(data)
        archive.addfile(member, io.BytesIO(data))
PY

cd "$build"
tar -xf "$name.tar.xz"
cp "$kit/tools/StandaloneConsumer.swift" .
cd "$name"
shasum -a 256 -c MANIFEST.sha256
python3 scripts/tokens.py check
sources=()
for list in standalone-base-sources.list launcher-sources.list; do
  while IFS= read -r src; do
    sources+=("Sources/$src")
  done < "$list"
done
jobs=4
[[ -z "${CI:-}" ]] || jobs=$(sysctl -n hw.ncpu)
swiftc -j "$jobs" -parse-as-library -target arm64-apple-macos15.0 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -o ../consumer "${sources[@]}" ../StandaloneConsumer.swift
ONMAC_KIT_RESOURCES="$PWD/Resources" ../consumer "$build/sample.png"
[[ -s "$build/sample.png" ]]
cd "$build"
shasum -a 256 "$name.tar.xz" > "$name.tar.xz.sha256"
mkdir -p "$out"
mv "$name.tar.xz" "$name.tar.xz.sha256" "$out/"
cat "$out/$name.tar.xz.sha256"
