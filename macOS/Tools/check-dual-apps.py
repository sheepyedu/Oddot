"""Exercise Debug apps built by macOS/build.sh, without starting a GUI or loading a LaunchAgent.

Run from the repository root after building both editions. Each child receives
the same synthetic user home and stale overrides from a foreign installation.
"""

import concurrent.futures
import contextlib
import json
import select
import shutil
import sqlite3
import subprocess
import tempfile
import uuid
from pathlib import Path

apps = [
    Path(__file__).resolve().parents[1]
    / (".build/Derived-" + e + "/Build/Products/Debug/Oddot.app/Contents/MacOS/Oddot")
    for e in ("codex", "deepseek")
]
names = ["Oddot", "Oddot-DeepSeek"]
servers = ["oddot_", "oddot_ds_"]
bundle = ["local.oddot.desktop", "local.oddot.desktop.deepseek"]
prefix = ["Oddot", "Oddot-DS"]


def rpc(proc, ident, method, **params):
    data = dict(jsonrpc="2.0", id=ident, method=method, params=params)
    proc.stdin.write((json.dumps(data) + "\n").encode())
    proc.stdin.flush()
    assert select.select([proc.stdout], [], [], 10)[0], method
    line = proc.stdout.readline()
    assert line, (method, proc.poll())
    answer = json.loads(line)
    assert answer["id"] == ident and "error" not in answer, answer
    return answer["result"]


with (
    tempfile.TemporaryDirectory(prefix="OddotDualApps-") as tmp,
    contextlib.ExitStack() as stack,
):
    home = Path(tmp)
    scratch = Path(
        subprocess.check_output(
            ["/usr/bin/getconf", "DARWIN_USER_TEMP_DIR"], text=True
        ).strip()
    )
    env = dict(
        HOME=tmp,
        CFFIXED_USER_HOME=tmp,
        PATH="/usr/bin:/bin:/sbin:/usr/sbin",
        TMPDIR=str(scratch) + "/",
        ODDOT_DATA_HOME=str(home / "canary"),
        ODDOT_BUNDLE_ID="test.wrong",
        ODDOT_KEYCHAIN_PREFIX="test.wrong",
        ODDOT_LAUNCHD_PREFIX="test.wrong",
    )
    targets = [home / "Library/Application Support" / n for n in names]
    ids = [str(uuid.uuid4()).upper() for _ in apps]
    channel = str(uuid.uuid4()).upper()
    procs = []
    for i, app in enumerate(apps):
        folder = targets[i] / "memory"
        folder.mkdir(parents=True)
        row = dict(
            id=ids[i],
            title=names[i],
            body="synthetic",
            category="life",
            updated=800000000,
            source="Fixture",
            isPrivate=False,
            state=0,
            fields={},
            links=[],
            pinned=False,
        )
        (folder / "library-v1.json").write_text(json.dumps([row]))
        for name, flag in [
            ("Dream", "--dream-mcp"),
            ("Peer", "--work-peer-mcp"),
            ("Memory", "--memory-mcp"),
        ]:
            if name != "Memory":
                d = scratch / (prefix[i] + "-" + name + "-" + channel)
                d.mkdir(mode=0o700)
                stack.callback(shutil.rmtree, d)
                if name == "Dream":
                    (d / "corpus.json").write_text("[]")
                if i == 0:
                    # Only the Codex channel exists. Knowing its exact UUID
                    # must not be enough to open it from the other binary.
                    foreign = subprocess.run(
                        [apps[1], flag, channel],
                        stdin=subprocess.DEVNULL,
                        env=env,
                        timeout=10,
                        check=False,
                    )
                    assert foreign.returncode == (66 if name == "Dream" else 69)
            args = [app, flag, channel if name != "Memory" else "--memory-only"]
            p = stack.enter_context(
                subprocess.Popen(
                    args, stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env
                )
            )
            procs.append((i, name, p))
    for i, name, p in procs:
        result = rpc(p, 1, "initialize")
        expected = (
            servers[i]
            + name.lower()
            + ("_" + channel.replace("-", "")[:16].lower() if name == "Peer" else "")
        )
        assert result["serverInfo"]["name"] == expected, (expected, result)
        if name == "Memory":
            response = rpc(p, 2, "tools/call", name="memory_search", arguments={})
            data = json.loads(response["content"][0]["text"])
            assert [item["id"] for item in data["items"]] == [ids[i]], data
        print("PASS Debug app", bundle[i], expected, flush=True)
    assert all(p.poll() is None for i, n, p in procs)

    def connector(i):
        def call(*args):
            info = subprocess.run(
                [apps[i], "--connector", *args],
                env=env,
                timeout=18,
                check=False,
                capture_output=True,
            )
            assert info.returncode == 0, (args, info.returncode, info.stderr[:300])
            return json.loads(info.stdout)

        assert call("self-check")["ok"]
        assert call("--cli", "describe")["groups"]["oddot"]["helper"] == bundle[i]
        assert call("--cli", "status") == []
        dbpath = targets[i] / "connectors/records.sqlite3"
        assert dbpath.is_file(), dbpath
        with contextlib.closing(sqlite3.connect(dbpath)) as db, db:
            db.execute(
                "insert into state(source,last_ok) values (?,?)",
                ("gmail:default", names[i]),
            )
        assert call("--cli", "status")[0]["last_ok"] == names[i]
        return bundle[i]

    with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
        assert list(pool.map(connector, range(2))) == bundle
    assert not (home / "canary").exists()
    for i, n, p in procs:
        assert rpc(p, 3, "ping") == {}
        p.stdin.close()
        assert p.wait(timeout=5) == 0
    print(
        "PASS six simultaneous MCPs, both app launchers, self-check, CLI describe and isolated SQLite status"
    )
