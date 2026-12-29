#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"/..
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
umask 077
dir="$(mktemp -d "${TMPDIR:-/tmp}/oddot-provider-checks.XXXXXX")"
trap 'rm -rf "$dir"' EXIT
mkdir "$dir/sources"
cp Oddot/*.swift "$dir/sources/"
cp Tools/DeepSeekProviderChecks.swift "$dir/checks.swift"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$dir/sources/OddotApp.swift"

run_edition() {
    local edition="$1"
    local binary="$dir/OddotProviderChecks_${edition}_${dir##*.}"
    echo "Building isolated $edition provider checks"
    flags=(-D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE)
    if [[ "$edition" == deepseek ]]; then flags+=(-D ODDOT_EDITION_DEEPSEEK); fi
    xcrun swiftc -parse-as-library "${flags[@]}" -whole-module-optimization -Onone -swift-version 5 \
        -target "$(uname -m)-apple-macos26.0" "$dir"/sources/*.swift "$dir/checks.swift" -o "$binary"
    root="$dir/$edition-world"
    mkdir -p "$root/profile" "$root/tmp" "$root/connectors"
    touch "$root/connectors/CONNECTORS.md"
    isolated=(/usr/bin/env -i PATH=/usr/bin:/bin:/usr/sbin:/sbin HOME="$root/profile" CFFIXED_USER_HOME="$root/profile"
              ODDOT_PROJECT_ROOT="$root" TMPDIR="$root/tmp" LANG=en_US.UTF-8)
    "${isolated[@]}" "$binary"
    "${isolated[@]}" ODDOT_DREAM_PROVIDER=codex ODDOT_DEEPSEEK_API_KEY=benchmark-fixture \
        ODDOT_DEEPSEEK_BASE_URL=http://127.0.0.1:1 ODDOT_DEEPSEEK_MODEL=benchmark-model \
        ODDOT_DEEPSEEK_PROMPT_MODE=original "$binary"
}
run_edition deepseek &
deepseek_pid=$!
run_edition codex &
codex_pid=$!
result=0
wait "$deepseek_pid" || result=1
wait "$codex_pid" || result=1
exit "$result"
