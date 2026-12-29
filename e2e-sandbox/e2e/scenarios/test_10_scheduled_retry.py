"""Simulated provider quota failure with the real automatic retry policy."""

import json
import sqlite3
from contextlib import closing
from datetime import datetime, timedelta

from simulators import private_write
from worlds import builder

from e2e.scenarios.test_03_dreaming_notifications import (
    _cursor,
    _history,
    _timestamp,
    run_pass,
)

SCENARIO_ID = "10"
SCENARIO_NAME = "Scheduled quota backoff, restart and resume"
WORLD_PRESET = "daily-rich"


def _message(ctx, key, when):
    stamp = round(when.timestamp() * 1000)
    path = ctx.support / "feishu/messages.sqlite3"
    with closing(sqlite3.connect(f"{path.as_uri()}?mode=rw", uri=True)) as db, db:
        db.execute(
            "INSERT INTO messages VALUES(?,'atlas',?,?,'lan',1,'text',?,0,NULL,NULL)",
            (key, stamp, stamp, f"Atlas delivery check: {key}."),
        )
    return stamp


def _retry(ctx, at, *, new_import):
    initial = ctx.state()
    revisions = _history(ctx)["importRevisions"]
    ctx.check("Existing imports have a complete revision baseline", len(revisions) == 9 and "feishu" in revisions)
    ctx.check(
        "Clean history",
        initial["dreamIssue"] is None and initial["dreamRetryCount"] == 0,
    )
    ctx.set_clock(at.isoformat())
    ctx.set_agent_mode(fault="quota")
    begin = _cursor(ctx)
    reply = ctx.trigger_dream()
    ctx.check("Interrupted pass starts", reply.get("started") is True, reply)
    ctx.eventually(
        "Quota failure reaches the scheduler",
        lambda: not ctx.state()["dreamRunning"],
        35,
    )
    state = ctx.state()
    history = _history(ctx)
    events = [e for e in ctx.sim.json("/v1/events")["events"] if e["id"] > begin]
    ctx.check(
        "Provider returned a real fixture error before any completion",
        any(e["kind"] == "agent.exec" for e in events)
        and not any(e.get("tool") == "dream_complete" for e in events),
    )
    ctx.check(
        "Quota interruption persists and schedules one retry",
        state["dreamIssue"] == "quota_exhausted"
        and state["dreamRetryCount"] == 1
        and history["lastError"] == state["dreamIssue"]
        and history["retry"]["count"] == 1,
        state["dreamIssue"],
    )
    ctx.check(
        "Failed pass never advances the cursor or commits partial entries",
        state["dreamCursor"] == initial["dreamCursor"]
        and state["dreamEntryCount"] == initial["dreamEntryCount"],
    )
    due = state["dreamNextTrigger"]
    ctx.check("Retry is in the future", _timestamp(due) > _timestamp(state["clockIso"]))
    expected_revisions = dict(revisions)
    if new_import:
        mid = at + timedelta(minutes=7)
        ctx.check("New import lies strictly inside backoff", at.timestamp() < mid.timestamp() < _timestamp(due))
        ctx.set_clock(mid.isoformat())
        marker = _message(ctx, "during-backoff", mid)
        receipt = ctx.support / "feishu/status.json"
        status = builder.read_json(receipt)
        status.update(time=builder.iso(mid), last_ok=builder.iso(mid))
        private_write(receipt, json.dumps(status))
        expected_revisions["feishu"] = str(builder.swift(mid))
    restored = ctx.restart()
    ctx.check(
        "Retry deadline and quota interruption survive restart",
        restored["dreamNextTrigger"] == due
        and restored["dreamIssue"] == state["dreamIssue"]
        and restored["dreamCursor"] == initial["dreamCursor"]
        and _history(ctx)["importRevisions"] == revisions,
    )
    ctx.set_agent_mode(fault=None)
    ctx.set_clock((datetime.fromisoformat(due) - timedelta(minutes=1)).isoformat())
    seq = _cursor(ctx)
    early = ctx.trigger_dream("scheduledCheck")
    ctx.check(
        "Before the deadline no model call starts",
        early["started"] is False
        and early["skip"] == "not_due"
        and not any(
            e["id"] > seq and e["kind"] == "agent.exec"
            for e in ctx.sim.json("/v1/events")["events"]
        ),
        early,
    )
    resumed_at = datetime.fromisoformat(due) + timedelta(seconds=2)
    ctx.set_clock(resumed_at.isoformat())
    # Only a new successful import extends coverage through the retry instant.
    expected = resumed_at if new_import else at
    resolved = run_pass(ctx, "scheduledCheck", expected_cursor=expected.isoformat())
    history = _history(ctx)
    ctx.check("Only completed imports advance their revision", history["importRevisions"] == expected_revisions)
    if new_import:
        path = ctx.support / "dreaming/manifest-v1.sqlite3"
        with closing(sqlite3.connect(f"{path.as_uri()}?mode=ro", uri=True)) as db:
            rows = db.execute(
                "SELECT source,pending,ref FROM events WHERE event_ms=?", (marker,)
            ).fetchall()
        ctx.check(
            "Backoff import was indexed, cleared and recorded as seen",
            len(rows) == 1 and rows[0][:2] == ("feishu", 0) and rows[0][2] in history["seen"],
        )
    second = ctx.trigger_dream("scheduledCheck")
    ctx.check(
        "Same instant cannot replay the successful interval",
        second["started"] is False
        and not ctx.state()["dreamRunning"]
        and ctx.state()["dreamEntryCount"] == resolved["dreamEntryCount"],
        second,
    )
    label = "new_import" if new_import else "unchanged"
    ctx.metrics.setdefault("retry_cases", {})[label] = {
        "started": at.isoformat(), "due": due, "expected": expected.isoformat(), "cursor": resolved["dreamCursor"]
    }
    if not new_import:
        ctx.metrics["retry_due"] = due


def run(ctx):
    at = datetime.fromisoformat(ctx.meta["default_clock_iso"]) + timedelta(hours=2)
    _retry(ctx, at, new_import=False)
    # Stage the first row of a new sync so the second quota failure also has
    # genuine work to process. Publish its final row and receipt during backoff.
    at += timedelta(hours=2)
    _message(ctx, "before-backoff", at - timedelta(minutes=5))
    _retry(ctx, at, new_import=True)
    return ctx.result()
