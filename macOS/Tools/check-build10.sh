#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
umask 077
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/OddotBuild10.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
mkdir -p "$tmp/src" "$tmp/connectors"
touch "$tmp/connectors/CONNECTORS.md"
cp Oddot/*.swift Tools/Build10*Checks.swift "$tmp/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$tmp/src/OddotApp.swift"
cp Tools/mock-assistant.py "$tmp/mock-assistant"
chmod 700 "$tmp/mock-assistant"
export ODDOT_PROJECT_ROOT="$tmp"
for edition in CODEX DEEPSEEK; do
  if [[ -n "${ONLY_EDITION:-}" && "$edition" != "$ONLY_EDITION" ]];then continue;fi
  xcrun swiftc -parse-as-library -D "ODDOT_EDITION_$edition" -D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE \
    -whole-module-optimization -num-threads 3 -Onone -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    "$tmp"/src/*.swift -o "$tmp/check-$edition"
  for tz in Asia/Shanghai America/Los_Angeles UTC; do
    profile="$tmp/profile-$edition-${tz##*/}"
    mkdir -p "$profile"
    if [[ "$tz" == Asia/Shanghai ]]; then
      HOME="$profile" CFFIXED_USER_HOME="$profile" TZ="$tz" "$tmp/check-$edition"
    else
      HOME="$profile" CFFIXED_USER_HOME="$profile" TZ="$tz" "$tmp/check-$edition" --timeline-only
    fi
  done
done
