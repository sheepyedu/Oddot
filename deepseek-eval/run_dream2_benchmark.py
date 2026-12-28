#!/usr/bin/env python3
"""Run isolated Dreaming 2.0 live replay with Scheme 1 (Claude Code + DeepSeek)."""

import argparse
import os
import pathlib
import re
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
FROZEN_SOURCE = (
    pathlib.Path.home()
    / "Library/Application Support/orca/chat-scratch/8ff5f8f248681be8131a9d5aa7bbf8a9/live-test-profile"
)
DEFAULT_BASE_URL = "https://ark.cn-beijing.volces.com/api/compatible"
# Matches live-verify-reports baseline (2026-12-24T17:49:34Z / 2026-12-25 01:49:34 CST),
# runs exact apples-to-apples Cycles 1 & 2 vs Codex live-verify-reports, then Evening Daily + Review.
DEFAULT_CLOCKS = (
    "2026-12-24T17:49:34Z,"
    "2026-12-25T10:00:00+08:00,"
    "2026-12-25T12:00:00+08:00,"
    "2026-12-25T22:00:00+08:00"
)


def load_volcengine_key() -> str:
    env_key = os.environ.get("ODDOT_DEEPSEEK_API_KEY", "").strip()
    if env_key:
        return env_key
    cred = pathlib.Path.home() / ".dsh/.credentials.yaml"
    if cred.exists():
        for line in cred.read_text(encoding="utf-8").splitlines():
            m = re.match(r"^\s*VOLCENGINE_API_KEY:\s*(\S+)\s*$", line)
            if m:
                return m.group(1).strip("\"'")
    raise SystemExit("ERROR: Could not find VOLCENGINE_API_KEY or ODDOT_DEEPSEEK_API_KEY")


def prepare_profile(dest: pathlib.Path) -> None:
    if not FROZEN_SOURCE.is_dir():
        raise SystemExit(f"ERROR: Frozen profile missing: {FROZEN_SOURCE}")
    if dest.exists():
        shutil.rmtree(dest)
    shutil.copytree(FROZEN_SOURCE, dest, symlinks=False)
    # Mirror jarvis/ timing & sync metadata to oddot/ so Oddot's ConnectorTiming loads identically.
    jarvis_dir = dest / "jarvis"
    oddot_dir = dest / "oddot"
    if jarvis_dir.is_dir() and not oddot_dir.exists():
        shutil.copytree(jarvis_dir, oddot_dir)
    # Normalize sub-second cursor precision in disposable copy so ISO8601 whole-second baseline clock matches.
    hist_path = dest / "dreaming/history-v1.json"
    if hist_path.is_file():
        import json
        hist = json.loads(hist_path.read_text(encoding="utf-8"))
        if isinstance(hist.get("cursor"), (int, float)):
            hist["cursor"] = float(int(hist["cursor"]))
            hist_path.write_text(json.dumps(hist, ensure_ascii=False), encoding="utf-8")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--model", required=True, help="DeepSeek model ID (e.g. deepseek-v4-1-flash-261017)")
    parser.add_argument("--tag", required=True, help="Output tag under .eval-runs/")
    parser.add_argument("--clocks", default=DEFAULT_CLOCKS, help="Comma-separated ISO8601 clocks")
    parser.add_argument("--soft-deadline", type=int, default=10, help="Soft deadline minutes")
    parser.add_argument("--exclude-sources", default="", help="Optional comma-separated source IDs to exclude")
    parser.add_argument("--prompt-mode", default="tuned", choices=("tuned", "original"))
    parser.add_argument("--no-background", action="store_true")
    args = parser.parse_args()

    api_key = load_volcengine_key()
    run_dir = ROOT / ".eval-runs" / args.tag
    profile_dir = run_dir / "profile"
    report_dir = run_dir / "reports"
    if report_dir.exists():
        shutil.rmtree(report_dir)
    run_dir.mkdir(parents=True, exist_ok=True)
    prepare_profile(profile_dir)

    env = os.environ.copy()
    env.update(
        {
            "ODDOT_DREAM_PROVIDER": "claude-deepseek",
            "ODDOT_DEEPSEEK_BASE_URL": os.environ.get("ODDOT_DEEPSEEK_BASE_URL", DEFAULT_BASE_URL),
            "ODDOT_DEEPSEEK_API_KEY": api_key,
            "ODDOT_DEEPSEEK_MODEL": args.model,
            "ODDOT_DEEPSEEK_PROMPT_MODE": args.prompt_mode,
        }
    )

    cmd = [
        "bash",
        str(ROOT / "macOS/Tools/run-dream2-live.sh"),
        "--profile",
        str(profile_dir),
        "--report-dir",
        str(report_dir),
        "--clocks",
        args.clocks,
        "--soft-deadline",
        str(args.soft_deadline),
    ]
    if args.exclude_sources:
        cmd += ["--exclude-sources", args.exclude_sources]
    if not args.no_background:
        cmd.append("--run-background-after")

    print(f"[benchmark] tag={args.tag} model={args.model} prompt_mode={args.prompt_mode}", flush=True)
    print(f"[benchmark] reports={report_dir}", flush=True)
    proc = subprocess.run(cmd, env=env, cwd=ROOT)
    print(f"[benchmark] tag={args.tag} exited with code {proc.returncode}", flush=True)
    return proc.returncode


if __name__ == "__main__":
    sys.exit(main())
