#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
umask 077
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
area="$(mktemp -d "${TMPDIR:-/tmp}/OddotCorrections.XXXXXXXX")"
trap 'rm -rf -- "$area"' EXIT
mkdir "$area/src" "$area/tmp" "$area/connectors"
touch "$area/connectors/CONNECTORS.md"
cp Oddot/*.swift Tools/DreamCorrectionChecks.swift "$area/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$area/src/OddotApp.swift"
for edition in CODEX DEEPSEEK; do
    [[ -z "${ONLY_EDITION:-}" || "$ONLY_EDITION" == "$edition" ]] || continue
    xcrun swiftc -parse-as-library -D "ODDOT_EDITION_$edition" -D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE \
        -whole-module-optimization -num-threads 3 -Onone -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
        "$area"/src/*.swift -o "$area/check"
    profile="$area/profile-$edition"
    mkdir "$profile"
    /usr/bin/env -i HOME="$profile" CFFIXED_USER_HOME="$profile" TMPDIR="$area/tmp" \
        PATH=/usr/bin:/bin:/usr/sbin:/sbin LANG=en_US.UTF-8 ODDOT_PROJECT_ROOT="$area" \
        /usr/bin/sandbox-exec -p '(version 1) (allow default)
        (deny network-outbound (remote tcp "*:*") (remote udp "*:*"))
        (deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))
        (deny file-read* file-write* (regex #"^/.+/Library/(Preferences|Keychains|Application Support/Oddot[^/]*)(/|$)"))' "$area/check"
done
