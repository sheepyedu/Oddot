#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
dir=$(mktemp -d "${TMPDIR:-/tmp}/OddotUpdaterBuild.XXXXXXXX")
trap 'rm -rf -- "$dir"' EXIT
mkdir "$dir/connectors"
touch "$dir/connectors/CONNECTORS.md"
export ODDOT_PROJECT_ROOT="$dir"
cp Oddot/*.swift Tools/UpdaterChecks.swift "$dir/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$dir/OddotApp.swift"
for edition in CODEX DEEPSEEK; do
  name=Oddot
  if [[ "$edition" = DEEPSEEK ]]; then name='Oddot DeepSeek'; fi
  contents="$dir/$name.app/Contents"
  mkdir -p "$contents/MacOS"
  plutil -create xml1 "$contents/Info.plist"
  plutil -insert CFBundleExecutable -string Oddot "$contents/Info.plist"
  plutil -insert CFBundleIdentifier -string "test.oddot.updater.$edition" "$contents/Info.plist"
  plutil -insert CFBundlePackageType -string APPL "$contents/Info.plist"
  xcrun swiftc -parse-as-library -D "ODDOT_EDITION_$edition" -D ODDOT_MEMORY_TEST \
    -whole-module-optimization -Onone -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    "$dir"/*.swift -o "$contents/MacOS/Oddot"
  mkdir "$dir/home-$edition"
  HOME="$dir/home-$edition" CFFIXED_USER_HOME="$dir/home-$edition" "$contents/MacOS/Oddot"
done
