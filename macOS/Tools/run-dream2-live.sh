#!/bin/bash
set -euo pipefail
original="$PWD"
cd "$(dirname "$0")"/..
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
umask 077
dir=$(mktemp -d "${TMPDIR:-/tmp}/oddot-dream2-replay.XXXXXX")
trap 'rm -rf "$dir"' EXIT

if [[ -n "${DREAM2_PREBUILT_BIN:-}" && -x "${DREAM2_PREBUILT_BIN}" ]]; then
    cp "${DREAM2_PREBUILT_BIN}" "$dir/Dream2LiveReplay"
    chmod 700 "$dir/Dream2LiveReplay"
else
    mkdir "$dir/sources"
    cp Oddot/*.swift "$dir/sources/"
    sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$dir/sources/OddotApp.swift"

    awk '
        {print}
        /let encoded = try JSONSerialization.data\(withJSONObject: value\)/ {
            print "                        Dream2Capture.returned(name, value)"; replies++
        }
        /if let deltaIndex, let contract \{/ {
            print "            Dream2Capture.indexed(deltaIndex, contract)"; indexes++
        }
        END {if (replies != 1 || indexes != 1) exit 1}
    ' Oddot/DreamHarness.swift > "$dir/sources/DreamHarness.swift"
    awk '
        {print}
        /@MainActor static func active\(at now: Date, lastInteraction: Date\?\) -> Bool \{/ {
            print "        if let active = Dream2LiveReplay.simulatedActivity { return active }"; hooks++
        }
        END {if (hooks != 1) exit 1}
    ' Oddot/DreamAttention.swift > "$dir/sources/DreamAttention.swift"

    zstd=()
    for library in /opt/homebrew/opt/zstd/lib/libzstd.a /usr/local/opt/zstd/lib/libzstd.a; do
        if [[ -f "$library" ]]; then zstd=(-D ODDOT_ZSTD "$library"); break; fi
    done

    xcrun swiftc -parse-as-library -D ODDOT_MEMORY_TEST -whole-module-optimization -Onone \
        -swift-version 5 -target "$(uname -m)-apple-macos26.0" ${zstd[@]+"${zstd[@]}"} \
        "$dir"/sources/*.swift Tools/Dream2LiveReplay.swift -o "$dir/Dream2LiveReplay"
fi

if [[ $# -eq 1 && "$1" == --compile-only ]]; then exit 0; fi
if [[ $# -eq 2 && "$1" == --build-to ]]; then
    mkdir -p "$(dirname "$2")"
    cp "$dir/Dream2LiveReplay" "$2"
    chmod 700 "$2"
    exit 0
fi

cd "$original"
unset ODDOT_PROJECT_ROOT ODDOT_WECHAT_DECRYPTED_DIR JARVIS_PROJECT_ROOT JARVIS_WECHAT_DECRYPTED_DIR
production="$(python3 -c 'import os, pwd; print(pwd.getpwuid(os.getuid()).pw_dir)')"
[[ "$production" == /* ]] || { echo 'Cannot identify the protected home directory' >&2; exit 1; }
/usr/bin/sandbox-exec \
    -D "PROD_JARVIS=$production/Library/Application Support/Jarvis" \
    -D "PROD_ODDOT=$production/Library/Application Support/Oddot" \
    -p '(version 1) (allow default) (deny file-read* file-write* (subpath (param "PROD_JARVIS"))) (deny file-read* file-write* (subpath (param "PROD_ODDOT")))' \
    "$dir/Dream2LiveReplay" "$@"
