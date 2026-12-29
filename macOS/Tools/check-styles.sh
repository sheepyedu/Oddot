#!/bin/bash
# Build an isolated harness, never launch an installed app or touch its defaults.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
area=$(mktemp -d "${TMPDIR%/}/OddotStyles.XXXXXX")
trap 'rm -rf "$area"' EXIT
out="${1:-$area/out}"
mkdir -p "$area"/{home,tmp} "$out"
if LC_ALL=en_US.UTF-8 grep -Ein '皮[肤]|s[k]in' Oddot/OddotStyle*.swift Oddot/StyleSettingsView.swift; then
    echo "Unexpected interface style terminology" >&2
    exit 1
fi

# Use the production model definitions without pulling in accounts or starting services.
{
    echo 'import SwiftUI'
    sed -n '/^enum Tone:/,/^}/p' Oddot/OddotStore.swift
    sed -n '/^enum Appearance:/,/^}/p' Oddot/OddotStore.swift
    sed -n '/^enum MemoryCategory:/,/^}/p' Oddot/MemoryStore.swift
} > "$area/Types.swift"
xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    -whole-module-optimization -Onone -D ODDOT_MEMORY_TEST -warnings-as-errors \
    Oddot/{OddotStyle,OddotStyleIconManager,StyleSettingsView,SheetDesign,Orb,Aurora,AuroraView,MemoryArt,BriefingArt}.swift \
    "$area/Types.swift" Tools/{AuroraChecks,SkyChecks,StyleChecks}.swift -o "$area/StyleChecks"

run_isolated() {
    env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$area/home" CFFIXED_USER_HOME="$area/home" \
        TMPDIR="$area/tmp/" "$@"
}
run_isolated "$area/StyleChecks" "$out" --unbundled
# Foundation resolves Bundle.main resources relative to a command-line
# executable. Stage the exact same Styles tree as the app without registering
# an application with Launch Services or exercising the Finder write path.
cp -R Resources/Styles "$area/Styles"
run_isolated "$area/StyleChecks" "$out"
