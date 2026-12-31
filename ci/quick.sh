#!/bin/bash
# Portable PR checks. Install locked dependencies before running (see README).
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/oddot-quick.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT

python3 -B -m unittest discover -s ci -p 'test_cleanup_native.py'

# Parse production sources together. Other targets include standalone scripts
# and files with the same basename, so parse those individually.
echo "Checking Swift syntax"
swiftc --version
swiftc -frontend -parse -swift-version 5 macOS/Oddot/*.swift
git ls-files -z -- '*.swift' ':(exclude,glob)macOS/Oddot/*.swift' |
  xargs -0 -P 3 -n 1 swiftc -frontend -parse -swift-version 5

echo "Checking both production catalogs, namespaces and styles"
for edition in codex deepseek; do
  other=codex
  if [[ "$edition" == codex ]]; then other=deepseek; fi
  ODDOT_EDITION="$edition" python3 -B macOS/Tools/project.py --check-styles Resources/Styles
  dir="$tmp/$edition"
  mkdir "$dir"
  swiftc -parse-as-library -swift-version 5 -D "ODDOT_EDITION_$(echo "$edition" | tr '[:lower:]' '[:upper:]')" \
    macOS/Oddot/OddotEdition.swift ci/EditionProbe.swift -o "$dir/probe"
  # Each process loads its catalog once from the directory containing the executable.
  "$dir/probe" "$edition" reject
  cp "editions/$other.json" "$dir/$edition.json"
  "$dir/probe" "$edition" reject
  cp "editions/$edition.json" "$dir/$edition.json"
  "$dir/probe" "$edition" "editions/$edition.json" >>"$tmp/names"
done
sort "$tmp/names" | uniq -d >"$tmp/conflicts"
if [[ -s "$tmp/conflicts" ]]; then
  echo "Edition namespaces overlap:" >&2
  cat "$tmp/conflicts" >&2
  exit 1
fi

echo "Checking Windows UI and offline behavior"
node -e 'if (Number(process.versions.node.split(".")[0]) < 24) throw Error("Node 24+ required")'
(
  cd windows
  npm run build
  mkdir "$tmp/home"
  HOME="$tmp/home" TMPDIR="$tmp" TZ=Asia/Shanghai node --test --test-concurrency=2 \
    tests/connector-chat.test.cjs tests/connector-schedule.test.cjs tests/connectors.test.cjs \
    tests/dream-continuity.test.cjs tests/dream-faults.test.cjs tests/life-stale.test.cjs \
    tests/phone-controls.test.cjs tests/voice-duplex.test.cjs tests/work-layout.test.cjs tests/wave1-life-dream.test.cjs
)

echo "Checking connectors, guides, remote protocol and relay"
./check python
