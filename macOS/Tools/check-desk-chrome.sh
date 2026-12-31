#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
umask 077
ulimit -c 0
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
area=$(mktemp -d "${TMPDIR:-/tmp}/OddotDeskChrome.XXXXXX")
trap 'rm -rf "$area"' EXIT
mkdir -p "$area"/{home,src}
cp Oddot/*.swift Tools/DeskChromeChecks.swift "$area/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$area/src/OddotApp.swift"
xcrun swiftc -parse-as-library -swift-version 5 -D ODDOT_ASSISTANT_FIXTURE -D ODDOT_MEMORY_TEST \
    -whole-module-optimization -num-threads 4 -Onone -target "$(uname -m)-apple-macos26.0" \
    "$area/src/"*.swift -o "$area/check"
HOME="$area/home" CFFIXED_USER_HOME="$area/home" "$area/check" -AppleShowScrollBars Always
