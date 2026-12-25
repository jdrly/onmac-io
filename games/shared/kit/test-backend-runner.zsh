#!/bin/zsh
set -euo pipefail
[[ "$(uname -s)" == Darwin ]] || { print -u2 "Run the Swift 6 tests on a Mac"; exit 1; }
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "${0:A:h}"
build=$(mktemp -d)
trap 'rm -rf "$build"' EXIT
jobs=4
[[ -z "${CI:-}" ]] || jobs=$(sysctl -n hw.ncpu)
swiftc -j "$jobs" -parse-as-library -target arm64-apple-macos15.0 \
  -strict-concurrency=complete -swift-version 6 -warnings-as-errors \
  -o "$build/test-runner" Sources/Backend.swift tools/BackendRunnerTests.swift
"$build/test-runner"
if "$build/test-runner" --negative >"$build/negative" 2>&1; then
  print -u2 "Expected the wrong exit code assertion to fail"
  exit 1
fi
grep -qx 'FAIL exit code' "$build/negative"
print 'PASS negative control'
