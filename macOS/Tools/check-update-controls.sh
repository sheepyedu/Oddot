#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/OddotUpdateControls.XXXXXX")
trap 'rm -r "$tmp"' EXIT
out="${1:-$PWD/.build/update-controls}"
mkdir "$tmp/home" "$tmp/src"
cp Oddot/*.swift "$tmp/src/"
# Select the existing segmented picker page on the test copy only.
cat >> "$tmp/src/Preferences.swift" <<'SWIFT'

extension PreferencePane {
    init(updates: Bool) {
        self.init()
        _page = State(initialValue: updates ? 4 : 0)
    }
}
SWIFT
cp Tools/UpdateControlChecks.swift "$tmp/UpdateControlChecks.swift"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$tmp/Root.swift"
sed 's/AppUpdater/UpdateUIStub/g;s/Bundle.main.infoDictionary/UpdateUIStub.bundleInfo/' Oddot/UpdateControls.swift > "$tmp/Controls.swift"
rm "$tmp/src/OddotApp.swift" "$tmp/src/UpdateControls.swift"
case "${ODDOT_EDITION:-codex}" in
    codex) edition=ODDOT_EDITION_CODEX ;;
    deepseek) edition=ODDOT_EDITION_DEEPSEEK ;;
    *) echo "Unknown ODDOT_EDITION" >&2; exit 2 ;;
esac
xcrun swiftc -parse-as-library -D "$edition" -D ODDOT_MEMORY_TEST -whole-module-optimization -Onone -swift-version 5 \
    -target "$(uname -m)-apple-macos26.0" "$tmp/src/"*.swift \
    "$tmp/Root.swift" "$tmp/Controls.swift" "$tmp/UpdateControlChecks.swift" -o "$tmp/UpdateControlChecks"
HOME="$tmp/home" CFFIXED_USER_HOME="$tmp/home" "$tmp/UpdateControlChecks" "$out"
