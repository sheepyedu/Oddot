#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
umask 077
ulimit -c 0
area="$(mktemp -d /private/tmp/OddotDual.XXXXXXXX)"
trap 'rm -rf "$area"' EXIT
mkdir "$area/sources"
cp Oddot/*.swift Tools/DualIsolationChecks.swift "$area/sources/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$area/sources/OddotApp.swift"
for edition in codex deepseek; do
    flag="$(/usr/bin/plutil -extract swiftCondition raw "../editions/$edition.json")"
    xcrun swiftc -parse-as-library -whole-module-optimization -num-threads 4 -Onone \
        -swift-version 5 -target "$(uname -m)-apple-macos26.0" -D"$flag" \
        "$area/sources/"*.swift -o "$area/$edition"
done

/usr/bin/python3 -B -c '
import json, os, select, subprocess, sys, uuid
from pathlib import Path

area = Path(sys.argv[1])
editions = ["codex", "deepseek"]
names = ["Oddot", "Oddot-DeepSeek"]
servers = ["oddot_memory", "oddot_ds_memory"]
shared = area / "same-user"
scratch = area / "tmp"
scratch.mkdir()

def environment(home):
    home.mkdir(exist_ok=True)
    (home / ".synthetic-home").touch()
    return dict(HOME=str(home), CFFIXED_USER_HOME=str(home), ODDOT_CHECK_HOME=str(home),
                PATH="/usr/bin:/bin", TMPDIR=str(scratch) + "/", LANG="en_US.UTF-8")

def run(i, option):
    return json.loads(subprocess.check_output([area / editions[i], option], timeout=12,
                                             env=environment(shared)))

support = shared / "Library/Application Support"
legacy = support / "Jarvis"
legacy.mkdir(parents=True)
(legacy / "memory").mkdir()
(legacy / "memory/library-v1.json").write_text("[]")
reports = [run(i, "--report") for i in range(2)]
assert reports[0].keys() == reports[1].keys()
for key in reports[0]:
    assert reports[0][key] != reports[1][key], key
for i, report in enumerate(reports):
    suffix = ".deepseek" if i else ""
    bundle = "local.oddot.desktop" + suffix
    prefix = "local.oddot" + suffix
    assert report["bundle"] == bundle, report
    assert Path(report["support"]).resolve() == (support / names[i]).resolve(), report
    assert report["releases"] == names[i] + "-Releases"
    assert Path(report["manifest"]).resolve() == (support / report["releases"] / "stable/manifest.json").resolve(), report
    assert Path(report["cache"]).resolve() == (shared / "Library/Caches" / bundle / "updates").resolve(), report
    assert report["keychain"] == report["launchd"] == prefix
    assert report["schedule"] == prefix + ".connector.sync"
    assert report["memory"] == servers[i] and report["dream"] == servers[i].replace("memory", "dream")
    assert report["peer"] == servers[i].replace("memory", "peer_")
    assert report["temp"] == ["Oddot", "Oddot-DS"][i]
    assert Path(report["peerDirectory"]).name.startswith(report["temp"] + "-Peer-")
    assert report["filter"] == str(47890+i)
    assert report["lan"] == str(47910+i)
    assert report["assistant"] == prefix + ".assistant.responses"
    assert report["source"] == prefix + ".source"
print("PASS", len(reports[0]), "disjoint same-user namespaces, migration skip, Dream exclusions and peer routing", flush=True)

# Assert real sandbox behavior. An unsupported regex can compile but match only one edition.
for i in range(2):
    command = ["/usr/bin/sandbox-exec", *run(i, "--sandbox"), "/bin/cat"]
    for target in [support / name / "test" for name in names] + [
        scratch / (prefix + "-" + kind + "-fixture") for prefix in ["Oddot", "Oddot-DS"]
        for kind in ["Dream", "Memory", "Assistant"]
    ]:
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_text("test")
        assert subprocess.run([*command, target], capture_output=True, timeout=5).returncode != 0, target
    assert subprocess.check_output([*command, legacy / "memory/library-v1.json"], timeout=5) == b"[]"
print("PASS sandbox blocks both profiles and both families of private scratch paths", flush=True)

def rpc(proc, ident, method, **params):
    data = dict(jsonrpc="2.0", id=ident, method=method, params=params)
    proc.stdin.write((json.dumps(data) + "\n").encode())
    proc.stdin.flush()
    assert select.select([proc.stdout], [], [], 10)[0], method
    answer = json.loads(proc.stdout.readline())
    assert answer["id"] == ident and "error" not in answer, answer
    return answer["result"]

def check(homes):
    ids = [str(uuid.uuid4()).upper() for _ in editions]
    original, procs = {}, []
    try:
        for i, home in enumerate(homes):
            folder = home / "Library/Application Support" / names[i] / "memory"
            folder.mkdir(parents=True)
            file = folder / "library-v1.json"
            row = dict(id=ids[i], title=editions[i], body="synthetic", category="life", updated=800000000,
                       source="Fixture", isPrivate=False, state=0, fields={}, links=[], pinned=False)
            original[file] = json.dumps([row]).encode()
            file.write_bytes(original[file])
            env = environment(home)
            # Even an inherited override from the other launcher cannot redirect the Swift CLI.
            env["ODDOT_DATA_HOME"] = str(home / "Library/Application Support" / names[1-i])
            procs.append(subprocess.Popen([area / editions[i], "--memory-mcp", "--memory-only"],
                         stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env))
        for i, p in enumerate(procs):
            assert rpc(p, 1, "initialize")["serverInfo"]["name"] == servers[i]
        assert all(p.poll() is None for p in procs)
        for i, p in enumerate(procs):
            def invoke(n, name, **args):
                return json.loads(rpc(p, n, "tools/call", name=name, arguments=args)["content"][0]["text"])
            assert [item["id"] for item in invoke(2, "memory_search")["items"]] == [ids[i]]
            assert invoke(3, "memory_get", id=ids[1-i])["error"] == "not_found"
            assert rpc(p, 4, "ping") == {}
        for p in procs:
            p.stdin.close()
            assert p.wait(timeout=5) == 0
        for path, data in original.items():
            assert path.read_bytes() == data
    finally:
        for p in procs:
            if p.poll() is None:
                p.kill()
                p.wait()

check([area / "home1", area / "home2"])
check([shared, shared])
print("PASS simultaneous --memory-mcp oddot_memory / oddot_ds_memory in separate and shared homes, own rows only")
' "$area"
