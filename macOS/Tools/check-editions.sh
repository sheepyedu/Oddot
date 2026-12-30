#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
snapshot="$(mktemp -d "${TMPDIR:-/tmp}/OddotEditions.XXXXXX")"
trap 'rm -rf "$snapshot"' EXIT
ulimit -c 0

if ODDOT_EDITION=invalid /usr/bin/python3 Tools/project.py --isolated >"$snapshot/invalid" 2>&1; then
  echo "An unknown ODDOT_EDITION was accepted" >&2
  exit 1
fi
grep -Fq 'Unknown ODDOT_EDITION' "$snapshot/invalid"
/usr/bin/python3 -B -c '
import json, re, shutil, sys, tempfile
from pathlib import Path
sys.path.insert(0, "../connectors/tools")
from check_distribution import audit_edition

def reject(info, root):
    try:
        audit_edition(info, root)
    except ValueError:
        return
    raise SystemExit("Accepted mismatched production identity or catalog")

for edition in ("codex", "deepseek"):
    source = Path("../editions", edition + ".json")
    config = json.loads(source.read_text())
    assert config["id"] == edition and config["swiftCondition"] == "ODDOT_EDITION_" + edition.upper()
    assert type(config["supportsWeChatImport"]) is bool
    other = "codex" if edition == "deepseek" else "deepseek"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp)
        info = dict(CFBundleName="Oddot", CFBundleExecutable="Oddot", CFBundleDisplayName="Oddot",
                    CFBundleIdentifier=config["bundleID"])
        reject(info, root)
        shutil.copy(source, root)
        audit_edition(info, root)
        reject(dict(info, CFBundleIdentifier="unknown"), root)
        reject(dict(info, CFBundleIdentifier=json.loads(Path("../editions", other + ".json").read_text())["bundleID"]), root)
        (root / source.name).write_bytes(source.read_bytes() + b" ")
        reject(info, root)
        shutil.copy(source, root)
        shutil.copy(Path("../editions", other + ".json"), root)
        reject(info, root)
forbidden = re.compile(r"国内版|国际版|海外版|(?:DeepSeek|Codex)\s*版|\b(?:CN|Global|Domestic|International|Overseas|DeepSeek|Codex)\s+Edition\b", re.I)
files = list(Path("Oddot").glob("*Connector*.swift")) + list(Path("Resources").glob("*.lproj/InfoPlist.strings"))
for path in files + [Path("Oddot/OddotEdition.swift"), Path("Oddot/ExtraSources.swift"), Path("Info.plist")]:
    if forbidden.search(path.read_text()):
        raise SystemExit(f"Forbidden user-facing label in {path}")
print("PASS build metadata, invalid identities, mismatched catalogs and user-facing labels")
'
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw Resources/en.lproj/InfoPlist.strings)" == Oddot ]]
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw Resources/zh-Hans.lproj/InfoPlist.strings)" == 奇异点 ]]

python="$(xcrun --find python3)"
"$python" -B ../connectors/tools/package_wechat.py --fixture "$snapshot/Oddot-WeChat.zip"
"$python" -B Tools/Exchange/build.py --stage "$snapshot/definitions"
mkdir "$snapshot/src"
cp Oddot/*.swift Tools/EditionChecks.swift "$snapshot/src/"
sed '/@main struct OddotDesktop/,/^}/d' Oddot/OddotApp.swift > "$snapshot/src/OddotApp.swift"
for edition in codex deepseek; do
  dir="$snapshot/$edition"
  mkdir -p "$dir/home"
  cp "../editions/$edition.json" "$dir/"
  flag="$(/usr/bin/plutil -extract swiftCondition raw "$dir/$edition.json")"
  xcrun swiftc -parse-as-library -whole-module-optimization -num-threads 4 -Onone -swift-version 5 \
    -target "$(uname -m)-apple-macos26.0" -D"$flag" "$snapshot/src/"*.swift -o "$dir/check"
  HOME="$dir/home" CFFIXED_USER_HOME="$dir/home" /usr/bin/sandbox-exec -f Tools/check-preferences.sb \
    "$dir/check" "$edition" "$snapshot"
done
