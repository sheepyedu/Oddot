"""Offline check that the embedded providers still match the reviewed release."""
import hashlib
import json
import subprocess
import sys
from pathlib import Path

root = Path(__file__).resolve().parents[1]
review = json.loads((root / "connector-source.json").read_text())
checkout = Path(sys.argv[1]).resolve() if len(sys.argv) == 2 else root
if checkout != root:
    commit = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=checkout).decode().strip()
    if commit != review["commit"]:
        raise SystemExit("Use the pinned connector revision for this release")
for file, digest in review["files"].items():
    for base in {root, checkout}:
        path = base / file
        if path.is_symlink() or hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise SystemExit(f"Connector source differs: {file}")
print("Verified pinned connector runtime", review["commit"], len(review["files"]))
