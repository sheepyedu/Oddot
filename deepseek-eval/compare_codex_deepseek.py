#!/usr/bin/env python3
"""Compare Codex Dreaming 2.0 baseline vs DeepSeek 1017 & 1214 replay reports."""

import argparse
import glob
import json
import os
import pathlib
from collections import Counter


def load_run(report_dir: pathlib.Path) -> dict:
    summary_path = report_dir / "summary.json"
    summary = json.loads(summary_path.read_text(encoding="utf-8")) if summary_path.exists() else {}
    cycles = []
    for p in sorted(glob.glob(str(report_dir / "cycle-*.json"))):
        cycles.append(json.loads(pathlib.Path(p).read_text(encoding="utf-8")))
    return {"dir": str(report_dir), "summary": summary, "cycles": cycles}


def summarize_cycle(c: dict) -> dict:
    inp = c.get("inputDeltaSummary") or {}
    entries = c.get("newEntries") or []
    total_in = sum((e.get("trace") or {}).get("tokensIn") or 0 for e in entries)
    total_out = sum((e.get("trace") or {}).get("tokensOut") or 0 for e in entries)
    total_cached = sum((e.get("trace") or {}).get("cachedTokens") or 0 for e in entries)
    retries = sum((e.get("trace") or {}).get("retries") or 0 for e in entries)
    ins = sum(len(e.get("inserted") or []) for e in entries)
    upd = sum(len(e.get("updated") or []) for e in entries)
    mrg = sum(len(e.get("mergedIDs") or []) for e in entries)
    dl = sum(len(e.get("deletedIDs") or []) for e in entries)
    todos_add = sum(e.get("addedTodos") or 0 for e in entries)
    todos_chg = sum(e.get("changedTodos") or 0 for e in entries)
    moments = sum(len(e.get("moments") or []) for e in entries)
    rej = []
    calls = Counter()
    stages = []
    for e in entries:
        stages.append(e.get("stage"))
        au = (e.get("trace") or {}).get("audit") or {}
        for r in au.get("rejected") or []:
            rej.append(r)
        for k, v in (au.get("calls") or {}).items():
            calls[k] += v
    rev = c.get("dailyReview")
    rev_len = len(rev.get("body") or "") if isinstance(rev, dict) else 0
    return {
        "cycleIndex": c.get("cycleIndex"),
        "label": c.get("label"),
        "clock": c.get("clockISO"),
        "wall_s": round(c.get("elapsedWallSeconds") or 0, 1),
        "mem": f"{c.get('beforeMemoryCount')}->{c.get('afterMemoryCount')}",
        "todo": f"{c.get('beforeTodoCount')}->{c.get('afterTodoCount')}",
        "delta": inp.get("deltaCount"),
        "read_refs": len(c.get("readEventRefs") or []),
        "fully_read": len(c.get("fullyReadEventRefs") or []),
        "stages": stages,
        "tokens_in": total_in,
        "tokens_cached": total_cached,
        "cache_pct": round(100.0 * total_cached / total_in, 1) if total_in else 0.0,
        "tokens_out": total_out,
        "retries": retries,
        "ins": ins,
        "upd": upd,
        "mrg": mrg,
        "del": dl,
        "todos_add": todos_add,
        "todos_chg": todos_chg,
        "moments": moments,
        "rejected_count": len(rej),
        "rejected_sample": rej[:5],
        "calls": dict(calls),
        "review_chars": rev_len,
        "error": c.get("error"),
        "bg_ran": c.get("backgroundRan"),
        "bg_after": len(c.get("backgroundQueueAfter") or []),
    }


def memory_diff_overlap(run_a: dict, run_b: dict, cycle_idx: int) -> dict:
    def touched_ids(run: dict) -> dict:
        ca = next((c for c in run["cycles"] if c.get("cycleIndex") == cycle_idx), None)
        if not ca:
            return {"updated": set(), "merged": set(), "deleted": set(), "inserted_titles": []}
        upd, mrg, dl, ins_ids = set(), set(), set(), set()
        for e in ca.get("newEntries") or []:
            upd.update(e.get("updated") or [])
            mrg.update(e.get("mergedIDs") or [])
            dl.update(e.get("deletedIDs") or [])
            ins_ids.update(e.get("inserted") or [])
        by_id = {m["id"]: m.get("title", "") for m in (ca.get("afterMemories") or [])}
        return {
            "updated": upd,
            "merged": mrg,
            "deleted": dl,
            "inserted_count": len(ins_ids),
            "updated_titles": [by_id.get(i, i[:8]) for i in sorted(upd)][:10],
        }

    ta, tb = touched_ids(run_a), touched_ids(run_b)
    return {
        "updated_overlap": len(ta["updated"] & tb["updated"]),
        "updated_a": len(ta["updated"]),
        "updated_b": len(tb["updated"]),
        "merged_overlap": len(ta["merged"] & tb["merged"]),
        "merged_a": len(ta["merged"]),
        "merged_b": len(tb["merged"]),
        "deleted_overlap": len(ta["deleted"] & tb["deleted"]),
        "deleted_a": len(ta["deleted"]),
        "deleted_b": len(tb["deleted"]),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--codex", required=True)
    parser.add_argument("--ds1017", required=True)
    parser.add_argument("--ds1214", required=True)
    args = parser.parse_args()

    runs = {
        "Codex (live-verify)": load_run(pathlib.Path(args.codex)),
        "DeepSeek-1017": load_run(pathlib.Path(args.ds1017)),
        "DeepSeek-1214": load_run(pathlib.Path(args.ds1214)),
    }

    for name, data in runs.items():
        print(f"\n================ {name} ================")
        print("completed:", data["summary"].get("completed"), "provider:", data["summary"].get("provider", "codex"))
        for c in data["cycles"]:
            s = summarize_cycle(c)
            if s["cycleIndex"] == 0:
                print(f"  Cycle 0 [baseline] mem={s['mem']} todo={s['todo']} bg={s['bg_after']}")
                continue
            print(
                f"  Cycle {s['cycleIndex']} [{s['label']:10s}] {s['clock']} | wall={s['wall_s']:5.1f}s | "
                f"stages={s['stages']} | mem={s['mem']} todo={s['todo']} | "
                f"in={s['tokens_in']} ({s['cache_pct']}% cached) out={s['tokens_out']} ret={s['retries']} | "
                f"ins={s['ins']} upd={s['upd']} mrg={s['mrg']} del={s['del']} todo+={s['todos_add']} mom={s['moments']} | "
                f"read={s['read_refs']} rej={s['rejected_count']} revLen={s['review_chars']} err={s['error']}"
            )
            if s["calls"]:
                print("    calls:", s["calls"])
            if s["rejected_sample"]:
                print("    rejected_sample:", s["rejected_sample"])

    print("\n================ Mutation Overlap vs Codex (Cycles 1 & 2) ================")
    for idx in (1, 2):
        ov1017 = memory_diff_overlap(runs["Codex (live-verify)"], runs["DeepSeek-1017"], idx)
        ov1214 = memory_diff_overlap(runs["Codex (live-verify)"], runs["DeepSeek-1214"], idx)
        ov_ds = memory_diff_overlap(runs["DeepSeek-1017"], runs["DeepSeek-1214"], idx)
        print(f"Cycle {idx} Codex vs DS-1017:", ov1017)
        print(f"Cycle {idx} Codex vs DS-1214:", ov1214)
        print(f"Cycle {idx} DS-1017 vs DS-1214:", ov_ds)


if __name__ == "__main__":
    main()
