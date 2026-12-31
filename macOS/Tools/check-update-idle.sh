#!/bin/bash
set -eu -o pipefail
cd "$(dirname "$0")"/..
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/OddotUpdateIdle.XXXXXXXX")
trap 'rm -rf -- "$tmp"' EXIT
tmp=$(cd "$tmp" && pwd -P)
mkdir "$tmp/src" "$tmp/connectors"
touch "$tmp/connectors/CONNECTORS.md"
export ODDOT_PROJECT_ROOT="$tmp"
cp Oddot/*.swift Tools/UpdateIdleChecks.swift "$tmp/src/"
# Replace the transport in remoteTurn only. A mismatch fails before running tests.
sed -i '' '/func remoteTurn(/,$s/let client = RemoteRuntimeClient.shared/let client = UpdateFixtureTransport.shared/' "$tmp/src/WorkBridge.swift"
test "$(grep -c 'let client = UpdateFixtureTransport.shared' "$tmp/src/WorkBridge.swift")" -eq 1
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$tmp/src/OddotApp.swift"
# Only the isolated copy can synthesize a live turn without a real SSH session.
cat >> "$tmp/src/WorkView.swift" <<'SWIFT'

extension WorkSession {
    func fixtureRemoteTurn(_ driver: WorkRPC, operation: UUID) {
        runID = operation
        active = true
        current = Task {}
        live = driver
    }
}
SWIFT
cat >> "$tmp/src/MediaQueueRuntime.swift" <<'SWIFT'

extension MediaQueueRuntime {
    var fixtureHolding: Bool { updateHold != nil }
    func fixtureDrain(_ home: URL) {
        root = home
        drain = Task {}
    }
    func fixtureFinish() {
        finished(delay:0)
    }
}
SWIFT
for edition in CODEX DEEPSEEK; do
    homedir="$tmp/$edition"
    mkdir "$homedir"
    xcrun swiftc -parse-as-library -D "ODDOT_EDITION_$edition" -D ODDOT_MEMORY_TEST \
        -whole-module-optimization -num-threads 2 -Onone -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
        "$tmp/src/"*.swift -o "$tmp/check-$edition"
    HOME="$homedir" CFFIXED_USER_HOME="$homedir" "$tmp/check-$edition" "$homedir"
done
