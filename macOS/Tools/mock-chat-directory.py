#!/usr/bin/python3 -I
"""Exercise the real process cwd, never trust a path supplied in the prompt."""
import json
import os
from pathlib import Path
import re
import select
import time
import sys
import traceback

WORLD = Path(__file__).resolve().parent
if not WORLD.parent.name.startswith("OddotDirs.") or WORLD.name not in {"CODEX", "DEEPSEEK"}:
    sys.exit("Run via check-chat-directories.sh only")
CWD = Path.cwd()
ARGS = sys.argv[1:]


def write_marker(token):
    with open(token + ".marker", "x", encoding="utf-8") as marker:
        marker.write(str(CWD))


def reply(body, restricted):
    prefix = "Current question (JSON): "
    token = json.loads(next(line[len(prefix):] for line in body.splitlines() if line.startswith(prefix)))
    assert re.fullmatch("DIR_[A-Z0-9_]+", token)
    assert restricted == (token in {"DIR_MEMORY", "DIR_MEMORY_NEXT", "DIR_SELECTED", "DIR_SELECTED_NEXT", "DIR_MOBILE_A", "DIR_MOBILE_NEW", "DIR_MOBILE_GUIDE"})
    if restricted:
        assert CWD.parent == Path((WORLD / "temporary-root").read_text()).resolve()
        assert CWD.name.startswith("Oddot-DS-Claude-Home-" if WORLD.name == "DEEPSEEK" else "Oddot-Home-")
        assert "report.csv" not in os.listdir(".")
        return token + " restricted"
    # Only a synthetic full-access target may receive a relative write. Do not
    # change directories or create a missing target on behalf of the app.
    assert WORLD / "profile" / "home" in CWD.parents
    write_marker(token)
    return token + " [report](./report.csv)"


def send(**packet):
    print(json.dumps(packet), flush=True)


def codex():
    assert ARGS[0] == "app-server"
    desktop = WORLD / "profile" / "desktop" in CWD.parents
    session = "3abfc52e-5cae-4c42-a3d0-9ed0c8a511ff" if desktop else "directory-probe"
    expected = None
    configured = False
    restricted = None
    for line in sys.stdin:
        request = json.loads(line)
        method, params = request["method"], request.get("params", {})
        if method == "initialized":
            continue
        if method == "initialize":
            send(id=request["id"], result={})
        elif method == "config/read":
            assert Path(params["cwd"]).resolve() == CWD
            configured = True
            send(id=request["id"], result={"config": {}})
        elif desktop and method in ("thread/start", "thread/resume"):
            assert Path(params["cwd"]).resolve() == CWD
            if method == "thread/start":
                assert not params["ephemeral"] and params["threadSource"] == "oddot_desktop"
                expected = "DIR_DESKTOP_NEW"
            else:
                assert params["threadId"] == session
                expected = "DIR_DESKTOP_RESUME"
            send(id=request["id"], result={"thread": {"id": session, "ephemeral": False, "cwd": str(CWD)}})
        elif method == "thread/start":
            assert Path(params["cwd"]).resolve() == CWD
            restricted = params["sandbox"] == "read-only"
            assert params["approvalPolicy"] == "never"
            result = {"thread": {"id": session}, "modelProvider": params["modelProvider"]}
            if restricted:
                assert not configured and params["isolatedDynamicTools"]
                assert not params["environments"] and not params["selectedCapabilityRoots"]
                result.update(isolatedDynamicTools=True, sandbox={"type": "readOnly"})
            else:
                assert configured and params["sandbox"] == "danger-full-access"
            send(id=request["id"], result=result)
        elif method == "turn/start":
            assert params["threadId"] == session
            send(id=request["id"], result={"turn": {"id": "turn"}})
            send(method="turn/started", params={"threadId": session, "turn": {"id": "turn"}})
            prompt = params["input"][0]["text"]
            if desktop:
                assert expected is not None and prompt == expected
                write_marker(expected)
                text = expected
            else:
                assert restricted is not None
                text = reply(prompt, restricted)
                if text == "DIR_MOBILE_GUIDE restricted":
                    assert select.select([sys.stdin], [], [], 12)[0], "timed out waiting for phone guidance"
                    guide = json.loads(sys.stdin.readline())
                    assert guide["method"] == "turn/steer" and guide["params"]["expectedTurnId"] == "turn"
                    assert guide["params"]["input"][0]["text"] == "DIR_STEER"
                    send(id=guide["id"], result={"turnId": "turn"})
                    time.sleep(0.15)
            send(method="item/completed", params={"threadId": session, "turnId": "turn",
                 "item": {"id": "final", "type": "agentMessage", "text": text}})
            send(method="turn/completed", params={"threadId": session, "turn": {"id": "turn", "status": "completed"}})
            return
        else:
            raise AssertionError(method)
    raise AssertionError("no turn/start")


def claude():
    assert ARGS[ARGS.index("--input-format") + 1] == "stream-json"
    assert ARGS[ARGS.index("--model") + 1] == "probe"
    assert os.environ["ANTHROPIC_BASE_URL"] == "https://mock.invalid"
    mode = ARGS[ARGS.index("--permission-mode") + 1]
    if mode == "default":
        assert ARGS[ARGS.index("--tools") + 1] == "AskUserQuestion"
    else:
        assert mode == "bypassPermissions"
    packet = json.loads(sys.stdin.readline())
    assert packet["type"] == "user"
    text = reply(packet["message"]["content"][0]["text"], mode == "default")
    send(type="result", subtype="success", result=text)


try:
    with (WORLD / "calls.log").open("a") as log:
        print(CWD, file=log)
    (codex if WORLD.name == "CODEX" else claude)()
except Exception:
    with (WORLD / "fixture-error.log").open("a") as log:
        traceback.print_exc(file=log)
    sys.exit(1)
