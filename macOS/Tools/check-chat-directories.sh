#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
case "${ONLY_EDITION:-}" in
  ""|CODEX|DEEPSEEK) ;;
  *) echo "ONLY_EDITION must be CODEX or DEEPSEEK" >&2; exit 64 ;;
esac
umask 077
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
tmp="$(mktemp -d "${TMPDIR:-/tmp}/OddotDirs.XXXXXXXX")"
trap 'rm -rf -- "$tmp"' EXIT
tmp="$(cd "$tmp" && pwd -P)"
mkdir "$tmp/src"
cp Oddot/*.swift Tools/Directory{Home,Desktop,Edge}Checks.swift "$tmp/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$tmp/src/OddotApp.swift"

for edition in CODEX DEEPSEEK; do
  if [[ -n "${ONLY_EDITION:-}" && "$edition" != "$ONLY_EDITION" ]]; then continue; fi
  root="$tmp/$edition"
  mkdir -p "$root/profile" "$root/tmp" "$root/connectors"
  touch "$root/connectors/CONNECTORS.md"
  cp Tools/mock-chat-directory.py "$root/mock-assistant"
  chmod 700 "$root/mock-assistant"
  binary="$root/DirectoryChecks-$edition-${tmp##*.}"
  echo "Building isolated $edition chat directory checks"
  xcrun swiftc -parse-as-library -D "ODDOT_EDITION_$edition" -D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE \
    -whole-module-optimization -num-threads 3 -Onone -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
    "$tmp"/src/*.swift -o "$binary"
  # A separate process must reconstruct both the current selection and old message roots from disk.
  for phase in --seed --relaunch; do
    if ! /usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$root/profile" CFFIXED_USER_HOME="$root/profile" \
      ODDOT_PROJECT_ROOT="$root" TMPDIR="$root/tmp" LANG=en_US.UTF-8 "$binary" "$phase"; then
      if [[ -f "$root/fixture-error.log" ]]; then cat "$root/fixture-error.log" >&2; fi
      exit 1
    fi
  done
done
