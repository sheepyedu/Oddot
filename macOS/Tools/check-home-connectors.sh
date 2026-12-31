#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
umask 077
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/OddotHomeSync.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
mkdir "$tmp/src" "$tmp/connectors" "$tmp/tmp"
touch "$tmp/connectors/CONNECTORS.md"
python3 ../connectors/tools/package_wechat.py --fixture "$tmp/Oddot-WeChat.zip"
cp Oddot/*.swift Tools/{ChannelChecks,HomeSyncFixtures,HomeConnectorChecks}.swift "$tmp/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$tmp/src/OddotApp.swift"
for ed in CODEX DEEPSEEK;do
  if [[ -n "${ONLY_EDITION:-}" && "$ONLY_EDITION" != "$ed" ]]; then continue; fi
  mkdir "$tmp/profile-$ed"
  xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos26.0" -D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE \
    -D "ODDOT_EDITION_$ed" -whole-module-optimization -Onone -num-threads 3 "$tmp"/src/*.swift -o "$tmp/probe-$ed"
  /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$tmp/profile-$ed" CFFIXED_USER_HOME="$tmp/profile-$ed" \
    TMPDIR="$tmp/tmp" ODDOT_PROJECT_ROOT="$tmp" /usr/bin/sandbox-exec -f Tools/check-preferences.sb "$tmp/probe-$ed"
done
