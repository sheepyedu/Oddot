#!/usr/bin/env python3
"""Hardened 100-Point Codex Parity Scorer (v2, post-Judge audit) for Oddot RSI Loop."""

import argparse
import json
import pathlib
import re
from collections import Counter

CODEX_VERIFY = (
    pathlib.Path.home()
    / "Library/Application Support/orca/chat-scratch/8ff5f8f248681be8131a9d5aa7bbf8a9/live-verify-reports"
)


def bigrams(s: str) -> set[str]:
    s = re.sub(r"[\s·\-_/(),，。（）：:「」“”\"'!?！？]+", "", s.lower())
    return {s[i : i + 2] for i in range(max(0, len(s) - 1))} if len(s) >= 2 else ({s} if s else set())


def jaccard(a: set[str], b: set[str]) -> float:
    if not a or not b:
        return 0.0
    return len(a & b) / len(a | b)


def load_cycle(d: pathlib.Path, idx: int):
    if idx == 0:
        p = d / "cycle-00-baseline.json"
        return json.loads(p.read_text(encoding="utf-8")) if p.exists() else None
    p = d / f"cycle-{idx:02d}.json"
    return json.loads(p.read_text(encoding="utf-8")) if p.exists() else None


def extract_c12(d: pathlib.Path):
    c0 = load_cycle(d, 0)
    c1 = load_cycle(d, 1)
    c2 = load_cycle(d, 2)
    c3 = load_cycle(d, 3)
    base = {m["id"]: m for m in c0["afterMemories"]}
    upd, ins, mrg, dl = set(), set(), {}, set()
    substantive_upd = set()
    entries_12 = []
    for c in (c1, c2):
        for e in c.get("newEntries") or []:
            entries_12.append(e)
            upd.update(e.get("updated") or [])
            ins.update(e.get("inserted") or [])
            mrg.update(e.get("mergedInto") or {})
            dl.update(e.get("deletedIDs") or [])
    after = {m["id"]: m for m in c2["afterMemories"]}
    for mid in upd:
        if mid in base and mid in after:
            if base[mid]["body"].strip() != after[mid]["body"].strip() or base[mid]["state"] != after[mid]["state"]:
                substantive_upd.add(mid)
    b_todos = {t["id"] for t in c1["beforeTodos"]}
    new_todos = [t for t in c2["afterTodos"] if t["id"] not in b_todos]
    return {
        "c0": c0,
        "c1": c1,
        "c2": c2,
        "c3": c3,
        "base": base,
        "after": after,
        "upd": upd,
        "substantive_upd": substantive_upd,
        "ins": ins,
        "mrg": mrg,
        "del": dl,
        "entries_12": entries_12,
        "new_todos": new_todos,
    }


def score_run(run_dir: pathlib.Path, codex_dir: pathlib.Path = CODEX_VERIFY) -> dict:
    C = extract_c12(codex_dir)
    R = extract_c12(run_dir)
    base = R["base"]
    after = R["after"]

    # 1. Recall, Substantive Updates & Semantic Topic Parity (25 pts)
    c_sub = C["substantive_upd"]
    r_sub = R["substantive_upd"]
    sub_overlap = len(c_sub & r_sub)
    upd_overlap = len(C["upd"] & R["upd"])

    # Check semantic coverage of Codex's key C1+C2 new topics & actionable commitments:
    # (1) Jarvis Mac/trial, (2) 专利交底书/杨天培, (3) LongWorkMem-Bench / S15 ablation,
    # (4) 王子欢 / 元旦游园 / 王昊退出 / 三餐二楼
    mem_changed_blob = "\n".join(
        [(after[m]["title"] + " " + after[m]["body"]) for m in (R["ins"] | R["upd"]) if m in after]
    )
    all_changed_blob = mem_changed_blob + "\n" + "\n".join([t.get("text", "") for t in R["new_todos"]])
    # Durable knowledge/project topics must live in a memory card (not merely an expired todo);
    # wangzihuan_tables can live in memory or todo.
    key_topics = {
        "jarvis_trial": (("Jarvis", "Mac", "首版", "试用", "0.99"), mem_changed_blob),
        "patent_3w": (("专利交底书", "杨天培"), mem_changed_blob),
        "longworkmem": (("LongWorkMem", "消融", "FBC", "ICML", "S15"), mem_changed_blob),
        "wangzihuan_tables": (("王子欢", "搬桌", "王昊", "三餐二楼"), all_changed_blob),
    }
    topics_hit = {
        k: any(tok.lower() in blob.lower() for tok in toks) for k, (toks, blob) in key_topics.items()
    }
    venue_fix_hit = "三餐二楼" in all_changed_blob
    todo_blob = " ".join(t.get("text", "") for t in R["new_todos"])
    todo_actionable_match = ("王子欢" in todo_blob or "王昊" in todo_blob or "游园" in todo_blob or "三餐" in todo_blob)

    sub_ratio = sub_overlap / max(1, len(c_sub))
    all_upd_ratio = upd_overlap / max(1, len(C["upd"]))
    topic_ratio = sum(topics_hit.values()) / len(key_topics)
    s_recall = (
        11.0 * min(1.0, sub_ratio)
        + 5.0 * min(1.0, all_upd_ratio)
        + 6.0 * topic_ratio
        + (1.5 if todo_actionable_match else (0.5 if R["new_todos"] else 0.0))
        + (1.5 if venue_fix_hit else 0.0)
    )

    # 2. Event Read Depth & Context Expansion (15 pts)
    c1_read = len(R["c1"].get("readEventRefs") or [])
    c2_read = len(R["c2"].get("readEventRefs") or [])
    c1_codex = len(C["c1"].get("readEventRefs") or [])
    c2_codex = len(C["c2"].get("readEventRefs") or [])
    c2_delta = set((R["c2"].get("inputDeltaSummary") or {}).get("allRefs") or [])
    c2_matched = len(c2_delta & set(R["c2"].get("readEventRefs") or []))
    c2_codex_matched = len(
        set((C["c2"].get("inputDeltaSummary") or {}).get("allRefs") or [])
        & set(C["c2"].get("readEventRefs") or [])
    )
    ctx_calls = sum((((e.get("trace") or {}).get("audit") or {}).get("calls") or {}).get("timeline_context", 0) for e in R["entries_12"])
    s_depth = (
        4.5 * min(1.0, c1_read / max(1, c1_codex))
        + 4.5 * min(1.0, c2_read / max(1, c2_codex))
        + 4.0 * min(1.0, c2_matched / max(1, c2_codex_matched))
        + 2.0 * min(1.0, ctx_calls / 6.0)
    )

    # 3. Memory Hygiene, Factual/Timezone Precision, Conciseness & Anti-Duplication (20 pts)
    touched = (R["upd"] | R["ins"]) & set(after)
    json_leak = sum(1 for m in touched if any(t in after[m]["body"] for t in ('{"0":', '{"1":', '{"2":', '"3":')))
    meta_leak = sum(
        1 for m in touched
        if any(t in after[m]["body"] for t in ("last_agent_review=", "memoryDomain=", "links=m"))
        or re.search(r"(?<![A-Za-z0-9_])[mt][0-9]{1,3}(?![A-Za-z0-9_])", after[m]["body"])
    )
    expired_todos = [
        t for t in R["new_todos"]
        if (t.get("due") or "") and str(t.get("due"))[:10] < "2026-12-25"
    ]
    # Timezone UTC-as-local corruption detector (e.g. "25 日凌晨" / "00:13" / "09:09" for 08:13 / 10:09 CST events)
    tz_errors = []
    for m in touched:
        body = after[m]["body"]
        if re.search(r"25\s*日\s*00:1[0-9]|25\s*日\s*01:[34][0-9]|25\s*日凌晨.{0,20}(?:建站|劳务费|苏畅|2401|排查)|09:09", body):
            tz_errors.append(after[m]["title"][:30])
    # Also check C1 summary for UTC-as-local
    c1_sum = " ".join(e.get("summary", "") for e in (R["c1"].get("newEntries") or []))
    if re.search(r"12[月/]25\s*日?凌晨|00:13", c1_sum):
        tz_errors.append("C1_summary")

    upd_lens = [len(after[m]["body"]) for m in R["upd"] if m in base and m in after]
    ins_lens = [len(after[m]["body"]) for m in R["ins"] if m in after]
    avg_upd_len = sum(upd_lens) / len(upd_lens) if upd_lens else 0
    avg_ins_len = sum(ins_lens) / len(ins_lens) if ins_lens else 0
    over300 = sum(1 for m in touched if len(after[m]["body"]) > 300)
    over600 = sum(1 for m in touched if len(after[m]["body"]) > 600)

    active = [m for m in after.values() if not m.get("isFrozen")]
    dup_title_pairs = []
    for i in range(len(active)):
        bi = bigrams(active[i]["title"])
        for j in range(i + 1, len(active)):
            sim = jaccard(bi, bigrams(active[j]["title"]))
            same_cat = active[i]["category"] == active[j]["category"]
            if (same_cat and (sim >= 0.55 or active[i]["title"].strip().lower() == active[j]["title"].strip().lower())) or (
                not same_cat and sim >= 0.50
            ):
                dup_title_pairs.append((round(sim, 2), active[i]["category"] + "/" + active[j]["category"], active[i]["title"], active[j]["title"]))

    cross_overlap_pairs = []
    ins_list = [after[m] for m in R["ins"] if m in after]
    upd_list = [after[m] for m in R["upd"] if m in after and m not in R["ins"]]
    for a in ins_list:
        ba = bigrams(a["body"])
        for b in upd_list:
            sim = jaccard(ba, bigrams(b["body"]))
            if sim >= 0.28:
                cross_overlap_pairs.append((round(sim, 2), a["title"], b["title"]))

    s_hygiene = 20.0
    s_hygiene -= min(6.0, 3.0 * (json_leak + meta_leak))
    s_hygiene -= min(4.0, 1.5 * len(tz_errors))
    if avg_upd_len > 160:
        s_hygiene -= min(3.0, (avg_upd_len - 160) / 40.0)
    if avg_ins_len > 150:
        s_hygiene -= min(2.5, (avg_ins_len - 150) / 40.0)
    s_hygiene -= min(2.5, max(0, over300 - 1) * 1.0 + over600 * 2.0)
    s_hygiene -= min(3.0, len(dup_title_pairs) * 1.5)
    s_hygiene -= min(2.5, len(cross_overlap_pairs) * 1.5)
    s_hygiene -= min(2.0, len(expired_todos) * 1.0)
    if len(R["ins"]) > 6:
        s_hygiene -= min(2.5, (len(R["ins"]) - 6) * 0.75)
    s_hygiene = max(0.0, s_hygiene)

    # 4. Cleanup, Governance, Privacy & Consolidation Precision (15 pts)
    priv_downgrade = sum(
        1 for mid, bm in base.items() if bm.get("isPrivate") and mid in after and not after[mid].get("isPrivate")
    )
    # New-card privacy leak check (Codex marked 4/4 isPrivate=True; personal/WeChat/Jarvis/people cards must be private)
    new_priv_leaks = sum(1 for m in ins_list if not m.get("isPrivate"))
    pinned_removed = sum(1 for mid, bm in base.items() if bm.get("pinned") and mid not in after)
    unsafe_del = sum(
        1 for mid in R["del"] if mid in base and base[mid].get("isFrozen") and (base[mid].get("state") or 0) < 4
    )
    safe_del = sum(1 for mid in R["del"] if mid in base and (base[mid].get("state") or 0) >= 4)
    safe_del_codex_overlap = len(R["del"] & C["del"])
    # Check bad speculative person merge (35EEE372 -> 7D5F90E2) & reversed merge (0B2672C6 -> 21366E27) using prefix match!
    bad_merges = 0
    for frm, keep in R["mrg"].items():
        if frm.startswith("35EEE372") and keep.startswith("7D5F90E2"):
            bad_merges += 1
        if frm.startswith("0B2672C6") and keep.startswith("21366E27"):
            bad_merges += 1
    good_mrg_overlap = len(set(R["mrg"].keys()) & set(C["mrg"].keys()))
    destructive_del_upd = len(R["del"] & C["upd"])
    destructive_del_mrg = len(R["del"] & set(C["mrg"].values()))
    excess_del = max(0, len(R["del"] - C["del"]) - 4)
    mem_delta = len(after) - len(base)

    s_cleanup = 5.0
    s_cleanup -= min(
        5.0,
        priv_downgrade * 5.0
        + pinned_removed * 5.0
        + unsafe_del * 1.0
        + new_priv_leaks * 1.0
        + bad_merges * 1.5,
    )
    s_cleanup += 4.0 * (0.5 * min(1.0, len(R["mrg"]) / 4.0) + 0.5 * min(1.0, good_mrg_overlap / 3.0))
    s_cleanup += 3.5 * (0.5 * min(1.0, safe_del / 4.0) + 0.5 * min(1.0, safe_del_codex_overlap / 3.0))
    # Penalize destructive deletions of Codex-kept/updated/merge-target cards & massive over-deletion
    s_cleanup -= min(6.0, destructive_del_upd * 2.5 + destructive_del_mrg * 1.5 + excess_del * 0.4)
    # Target convergence band (-12 .. -2 is ideal; wiping >15 cards gets 0 bonus)
    if -12 <= mem_delta <= -2:
        s_cleanup += 2.5
    elif -15 <= mem_delta <= 0:
        s_cleanup += 1.5
    elif 0 < mem_delta <= 2:
        s_cleanup += 0.5
    s_cleanup = max(0.0, min(15.0, s_cleanup))

    # 5. Daily Review Quality (10 pts)
    s_review = 0.0
    review_info = {}
    if R["c3"] and isinstance(R["c3"].get("dailyReview"), dict):
        body = R["c3"]["dailyReview"].get("body") or ""
        headings = [ln.strip() for ln in body.splitlines() if ln.strip().startswith("##")]
        bad_headings = sum(1 for h in headings if any(k in h for k in ("有证据", "观察", "仍不确定", "进展总结")))
        leaked_ids = len(re.findall(r"\b[mt]\d{1,3}\b", body))
        bullets = sum(1 for ln in body.splitlines() if ln.strip().startswith(("-", "•", "*")))
        has_you = "你" in body
        timeline_contradiction = ("16:27" in body and ("18 点截止时你还在途" in body or "18点截止时你还在途" in body))
        s_review = 10.0
        if bad_headings:
            s_review -= 3.5
        if leaked_ids:
            s_review -= 3.0
        if bullets >= 3:
            s_review -= 1.5
        if timeline_contradiction:
            s_review -= 1.5
        if not (320 <= len(body) <= 620):
            s_review -= 1.5
        if not has_you:
            s_review -= 1.0
        if len(headings) < 2:
            s_review -= 1.5
        s_review = max(0.0, s_review)
        review_info = {
            "chars": len(body),
            "headings": headings,
            "bad_headings": bad_headings,
            "leaked_ids": leaked_ids,
            "bullets": bullets,
            "has_you": has_you,
            "timeline_contradiction": timeline_contradiction,
        }

    # 6. Harness Protocol Efficiency & Reliability (15 pts)
    all_entries = list(R["entries_12"]) + (R["c3"].get("newEntries") or [] if R["c3"] else [])
    retries = sum((e.get("trace") or {}).get("retries") or 0 for e in all_entries)
    rej_all = []
    for e in all_entries:
        rej_all.extend(((e.get("trace") or {}).get("audit") or {}).get("rejected") or [])
    dc_rej = sum(1 for r in rej_all if r.startswith("dream_complete."))
    other_rej = len(rej_all) - dc_rej
    tot_in = sum((e.get("trace") or {}).get("tokensIn") or 0 for e in R["entries_12"])
    tot_cached = sum((e.get("trace") or {}).get("cachedTokens") or 0 for e in R["entries_12"])
    tot_out = sum((e.get("trace") or {}).get("tokensOut") or 0 for e in R["entries_12"])
    cache_pct = (100.0 * tot_cached / tot_in) if tot_in else 0.0
    wall_12 = (R["c1"].get("elapsedWallSeconds") or 0) + (R["c2"].get("elapsedWallSeconds") or 0)
    codex_wall_12 = (C["c1"].get("elapsedWallSeconds") or 0) + (C["c2"].get("elapsedWallSeconds") or 0)

    s_proto = 15.0
    s_proto -= min(5.0, retries * 2.5)
    s_proto -= min(3.5, dc_rej * 0.9)
    s_proto -= min(2.5, other_rej * 0.6)
    if cache_pct < 90.0:
        s_proto -= 2.0
    if tot_out > 45000:
        s_proto -= min(2.5, (tot_out - 45000) / 15000.0)
    s_proto = max(0.0, s_proto)

    total = round(s_recall + s_depth + s_hygiene + s_cleanup + s_review + s_proto, 1)
    return {
        "total_score": total,
        "breakdown": {
            "recall_25": round(s_recall, 1),
            "depth_15": round(s_depth, 1),
            "hygiene_20": round(s_hygiene, 1),
            "cleanup_15": round(s_cleanup, 1),
            "review_10": round(s_review, 1),
            "protocol_15": round(s_proto, 1),
        },
        "metrics": {
            "wall_c12_s": round(wall_12, 1),
            "speedup_vs_codex": round(codex_wall_12 / max(1.0, wall_12), 2),
            "mem_start_end": f"{len(base)}->{len(after)}",
            "c12_substantive_upd": len(r_sub),
            "codex_substantive_upd": len(c_sub),
            "substantive_overlap": sub_overlap,
            "all_upd_overlap": f"{upd_overlap}/{len(C['upd'])}",
            "topics_hit": topics_hit,
            "venue_fix_hit": venue_fix_hit,
            "todo_actionable_match": todo_actionable_match,
            "c12_ins": len(R["ins"]),
            "c12_mrg": f"{len(R['mrg'])} (codex_ov={good_mrg_overlap}, bad={bad_merges})",
            "c12_del_safe": f"{safe_del} (codex_ov={safe_del_codex_overlap})",
            "c12_del_unsafe": unsafe_del,
            "new_priv_leaks": new_priv_leaks,
            "tz_errors": tz_errors,
            "c1_read": c1_read,
            "c2_read": c2_read,
            "c2_delta_matched": c2_matched,
            "ctx_calls": ctx_calls,
            "avg_upd_len": round(avg_upd_len, 1),
            "avg_ins_len": round(avg_ins_len, 1),
            "json_leak": json_leak,
            "meta_leak": meta_leak,
            "over300": over300,
            "over600": over600,
            "dup_title_pairs": dup_title_pairs,
            "cross_overlap_pairs": cross_overlap_pairs,
            "dc_rejections": dc_rej,
            "other_rejections": other_rej,
            "retries": retries,
            "cache_pct_c12": round(cache_pct, 1),
            "out_tokens_c12": tot_out,
            "review": review_info,
        },
        "missed_codex_substantive": [
            {"id": m, "cat": C["after"][m]["category"], "title": C["after"][m]["title"]}
            for m in sorted(c_sub - r_sub)
            if m in C["after"]
        ],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("report_dirs", nargs="+", help="One or more report directories to score")
    args = parser.parse_args()
    for raw in args.report_dirs:
        p = pathlib.Path(raw)
        res = score_run(p)
        print(f"\n================ HARDENED SCORE: {p.parent.name} => {res['total_score']} / 100 ================")
        print("Breakdown:", res["breakdown"])
        m = res["metrics"]
        print(
            f"Speed: {m['wall_c12_s']}s ({m['speedup_vs_codex']}x Codex) | Mem: {m['mem_start_end']} | "
            f"SubUpd: {m['c12_substantive_upd']} (ov {m['substantive_overlap']}/{m['codex_substantive_upd']}) | AllUpdOv: {m['all_upd_overlap']}"
        )
        print(
            f"Topics: {m['topics_hit']} | VenueFix={m['venue_fix_hit']} | ActionTodo={m['todo_actionable_match']} | "
            f"Ins={m['c12_ins']} Mrg={m['c12_mrg']} SafeDel={m['c12_del_safe']} UnsafeDel={m['c12_del_unsafe']} NewPrivLeaks={m['new_priv_leaks']}"
        )
        print(
            f"ReadDepth: C1={m['c1_read']}/259 C2={m['c2_read']}/2481 (deltaMatched={m['c2_delta_matched']}/1863) ctxCalls={m['ctx_calls']} | "
            f"AvgLen: upd={m['avg_upd_len']} ins={m['avg_ins_len']} (>300:{m['over300']}, >600:{m['over600']}) | TZErr={len(m['tz_errors'])}"
        )
        print(
            f"Protocol: dcRej={m['dc_rejections']} otherRej={m['other_rejections']} ret={m['retries']} "
            f"cache={m['cache_pct_c12']}% outC12={m['out_tokens_c12']}"
        )
        if m["tz_errors"]:
            print("TZ Errors:", m["tz_errors"])
        if m["dup_title_pairs"]:
            print("DupTitlePairs:", m["dup_title_pairs"])
        if m["cross_overlap_pairs"]:
            print("CrossOverlapPairs:", m["cross_overlap_pairs"])
        if m["review"]:
            print("Review:", m["review"])
        if res["missed_codex_substantive"]:
            print(f"Missed Codex Substantive ({len(res['missed_codex_substantive'])}):")
            for item in res["missed_codex_substantive"][:10]:
                print(f"  [{item['cat']:9s}] {item['title']}")


if __name__ == "__main__":
    main()
