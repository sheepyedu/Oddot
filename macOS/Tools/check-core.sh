#!/bin/bash
# Compile each set of Swift flags once per invocation. No persistent binaries
# or shared profiles. Preserve the individual runners' arguments and sandboxes.
set -euo pipefail
cd "$(dirname "$0")"/..
umask 077
ulimit -c 0
suite=${1:-all}
if (( $# )); then shift; fi
case "$suite" in
    all|focused) [[ $# == 0 ]] || exit 64 ;;
    assistant|home|dream2|build10|corrections) ;;
    *) echo 'Expected all, focused, assistant, home, dream2, build10, or corrections' >&2; exit 64 ;;
esac
case "${ONLY_EDITION:-}" in ""|CODEX|DEEPSEEK) ;; *) echo 'Invalid ONLY_EDITION' >&2; exit 64 ;; esac
if [[ "$suite" == assistant || "$suite" == dream2 ]]; then ONLY_EDITION=CODEX; fi
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
work="$(mktemp -d "${TMPDIR:-/tmp}/OddotCore.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
work="$(cd "$work" && pwd -P)"
src="$work/src"
mkdir "$src"
cp Oddot/*.swift Tools/Build10*Checks.swift Tools/{CoreChecks,HomeSyncFixtures,HomeConnectorChecks,DreamCorrectionChecks,Dream2Checks}.swift "$src/"
cp Tools/{AssistantRoute,ModelInputHook,HookObservation,ProfileMigration}Checks.swift "$src/"
cp Tools/{WorkScope,MultiAccount,Consolidation,DreamInput,Edit,Dispatch,Channel,Notification,Question,Runtime,Completion,Transaction,RecoveryBoundary,Setup,FirstDream,Assistant}Checks.swift "$src/"
# Leave the standalone entry points intact in the checkout.
sed -i '' 's/^@main //' "$src"/{Assistant,Build10,Dream2,DreamCorrection,HomeConnector}Checks.swift
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$src/OddotApp.swift"
if [[ "$suite" == all || "$suite" == focused || "$suite" == home ]]; then
    python3 -B ../connectors/tools/package_wechat.py --fixture "$work/Oddot-WeChat.zip"
fi

run_assistant() {
    local dir="$ODDOT_PROJECT_ROOT"
    if [[ $# == 0 || "${1:-}" == --regional-inputs ]]; then
        # Exercise the shipped Python adapter, signed-definition pin and Swift readers together.
        HOME="$dir/profile" CFFIXED_USER_HOME="$dir/profile" /usr/bin/python3 -I -S -B -c '
import json, sys
from pathlib import Path
sys.path[:0] = ["Tools/Exchange", "Resources/OddotID", "../connectors"]
from build import definition
import connector_sources as cs
folder = Path(sys.argv[1]) / "feishu-workspace"
source = folder.parent / "export.json"
source.write_text(json.dumps({
    "wiki": [{"node_token":"node", "raw_content":"序"*9000 + "文档尾段", "modified_time":1797652800}],
    "minutes": [{"minute_token":"meeting", "transcript":"稿"*9000 + "逐字稿尾段", "create_time":1797652800}],
    "meetings": [{"meeting_id":"video", "topic":"会议", "summary":"视频会议决议", "start_time":1797652800}],
}))
rows = cs.feishu_workspace_sync("",str(source))
cs.commit(folder, rows)
(folder/"definition.json").write_bytes(definition("feishu-workspace"))
(folder/"receipt.json").write_text(json.dumps({"scope":"fixture","date":0,"count":len(rows)}))
' "$dir"
    fi
    if [[ -n "${ODDOT_TEST_COPY:-}" ]]; then cp "$dir/Test Assistant" "$ODDOT_TEST_COPY/"; fi
    local command=("$dir/Test Assistant" "$@")
    if [[ "${1:-}" == --routing-only ]]; then
        cp Tools/check-assistant-routing.py "$dir/mock-assistant"
        chmod 700 "$dir/mock-assistant"
        command=("$dir/mock-assistant" --serve "${command[@]}")
    fi
    if [[ "${1:-}" == --recovery-only ]]; then
        command=(/usr/bin/sandbox-exec -f Tools/check-preferences.sb "${command[@]}")
    fi
    HOME="$dir/profile" CFFIXED_USER_HOME="$dir/profile" "${command[@]}"
}

run_suite() (
    set -e
    local kind=$1 name=$2
    shift 2
    local root="$work/$kind.$edition"
    local binary="$root/$name" profile="$root/profile-$edition"
    mkdir -p "$root/connectors" "$root/tmp"
    touch "$root/connectors/CONNECTORS.md"
    ln "$work/check" "$binary"
    export ODDOT_PROJECT_ROOT="$root"
    echo "Running $name ($edition)"
    case "$kind" in
        OddotHomeSync|OddotCorrections)
            mkdir "$profile"
            local sandbox=(-f Tools/check-preferences.sb)
            if [[ "$kind" == OddotHomeSync ]]; then
                cp "$work/Oddot-WeChat.zip" ../ci/connector-cases.json "$root/"
                if [[ -x ../connectors/.venv/bin/python ]]; then
                    local reader="$profile/session-runtime"
                    mkdir -p "$reader/python/bin"
                    ln -s "$PWD/../connectors/.venv/bin/python" "$reader/python/bin/python3.12"
                    ln -s "$PWD/../connectors" "$reader/modules"
                    cat >"$reader/run.py" <<'PYTHON'
from pathlib import Path
import sys
assert sys.argv[1:] == ["session-lookup"]
sys.path.insert(0, str(Path(__file__).parent/"modules"))
from oddot_connectors.session_lookup import main
raise SystemExit(main())
PYTHON
                fi
            else
                sandbox=(-p '(version 1) (allow default)
                    (deny network-outbound (remote tcp "*:*") (remote udp "*:*"))
                    (deny mach-lookup (global-name "com.apple.cfprefsd.agent") (global-name "com.apple.cfprefsd.daemon"))
                    (deny file-read* file-write* (regex #"^/.+/Library/(Preferences|Keychains|Application Support/Oddot[^/]*)(/|$)"))')
            fi
            /usr/bin/env -i HOME="$profile" CFFIXED_USER_HOME="$profile" TMPDIR="$root/tmp" LANG=en_US.UTF-8 \
                PATH=/usr/bin:/bin:/usr/sbin:/sbin ODDOT_PROJECT_ROOT="$root" /usr/bin/sandbox-exec "${sandbox[@]}" "$binary"
            ;;
        OddotBuild10|dream2-checks|assistant-test)
            cp Tools/mock-assistant.py "$root/mock-assistant"
            chmod 700 "$root/mock-assistant"
            export TMPDIR="$root/tmp/"
            if [[ "$kind" == OddotBuild10 ]]; then
                for tz in Asia/Shanghai America/Los_Angeles UTC; do
                    local home="$profile-${tz##*/}"
                    mkdir "$home"
                    if [[ "$tz" != Asia/Shanghai ]]; then set -- --timeline-only; fi
                    HOME="$home" CFFIXED_USER_HOME="$home" TZ="$tz" "$binary" "$@"
                done
            elif [[ "$kind" == assistant-test ]]; then
                mkdir "$root/profile"
                run_assistant "$@"
            else
                mkdir "$profile"
                HOME="$profile" CFFIXED_USER_HOME="$profile" "$binary" "$@"
            fi
            ;;
    esac
)

# A failing suite should not suppress the independent results that follow.
status=0
collect_suite() {
    set +e
    run_suite "$@"
    local rc=$?
    set -e
    if (( rc != 0 )); then
        echo "FAILED $2 ($edition) with exit $rc" >&2
        status=$rc
    fi
}

for edition in CODEX DEEPSEEK; do
    [[ -z "${ONLY_EDITION:-}" || "$ONLY_EDITION" == "$edition" ]] || continue
    echo "Compiling shared checks ($edition)"
    rm -f "$work/check"
    xcrun swiftc -parse-as-library -swift-version 5 -target "$(uname -m)-apple-macos26.0" \
        -D ODDOT_MEMORY_TEST -D ODDOT_ASSISTANT_FIXTURE -D "ODDOT_EDITION_$edition" \
        -whole-module-optimization -Onone -num-threads 3 "$src"/*.swift -o "$work/check"
    case "$suite" in
        home) run_suite OddotHomeSync HomeConnectorChecks ;;
        corrections) run_suite OddotCorrections DreamCorrectionChecks ;;
        build10) run_suite OddotBuild10 Build10Checks ;;
        dream2) run_suite dream2-checks Dream2Checks "$@" ;;
        assistant) run_suite assistant-test 'Test Assistant' "$@" ;;
        all|focused)
            collect_suite OddotHomeSync HomeConnectorChecks
            collect_suite OddotCorrections DreamCorrectionChecks
            collect_suite OddotBuild10 Build10Checks
            if [[ "$suite" == all && "$edition" == CODEX ]]; then
                collect_suite dream2-checks Dream2Checks
                collect_suite assistant-test 'Test Assistant' --recovery-only
            fi
            ;;
    esac
done
exit "$status"
