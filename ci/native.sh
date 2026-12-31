#!/bin/bash
# One Xcode machine, no distribution build or user profile.
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
tmp=$(mktemp -d "${TMPDIR:-/tmp}/oddot-native.XXXXXXXX")
trap '/usr/bin/python3 -I -B ci/cleanup_native.py "$tmp"' EXIT
mkdir "$tmp/home"
DEVELOPER_DIR="$(bash macOS/Tools/developer-dir.sh)"
export DEVELOPER_DIR
export HOME="$tmp/home" CFFIXED_USER_HOME="$tmp/home" TMPDIR="$tmp/"

# The two production type checks share no outputs. Join both before starting
# the native fixtures or cleaning their temporary HOME, even on a failure.
pids=()
trap 'for pid in $(jobs -pr); do kill "$pid" 2>/dev/null || true; done; wait; exit 1' INT TERM
for edition in CODEX DEEPSEEK; do
  echo "Checking macOS production sources ($edition)"
  xcrun swiftc -typecheck -parse-as-library -whole-module-optimization -swift-version 5 \
    -module-cache-path "$tmp/modules-$edition" -target "$(uname -m)-apple-macos26.0" \
    -D ODDOT_ZSTD -D "ODDOT_EDITION_$edition" macOS/Oddot/*.swift &
  pids+=("$!")
done
codex=0
deepseek=0
wait "${pids[0]}" || codex=$?
wait "${pids[1]}" || deepseek=$?
trap - INT TERM
echo "Type check exit codes: CODEX=$codex DEEPSEEK=$deepseek"
(( codex == 0 && deepseek == 0 )) || exit 1

# These fixtures require macOS signing tools or an Apple silicon helper.
(
  cd connectors
  .venv/bin/python -B -m pytest -q -ra -p no:cacheprovider tests/test_calendar_signature.py tests/test_wecom.py
)
bash macOS/Tools/feed-check.sh
bash macOS/Tools/check-filter-server.sh
bash macOS/Tools/check-styles.sh "$tmp/previews"
xcrun swift test --package-path ios/Packages/OddotMobileCore --scratch-path "$tmp/mobile" -j 3
