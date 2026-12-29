#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
DEVELOPER_DIR="$(bash Tools/developer-dir.sh)"
export DEVELOPER_DIR
derived="$PWD/.build/Derived${ODDOT_EDITION:+-$ODDOT_EDITION}"
export ODDOT_EDITION="${ODDOT_EDITION:-codex}"
configuration="${CONFIGURATION:-Debug}"
runtime="$(/usr/bin/python3 Tools/project.py --isolated)"
stage="$PWD/.build/$ODDOT_EDITION"
python="$PWD/../connectors/.venv/bin/python"
# A linked worktree may share the main checkout's locked interpreter. Always
# import the connector implementation from this worktree.
if [[ ! -x "$python" ]] && common="$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
  python="$(dirname "$common")/connectors/.venv/bin/python"
fi
if [[ ! -x "$python" ]]; then
  echo 'Missing connectors/.venv/bin/python. Set up the locked connector environment before building.' >&2
  exit 1
fi
(cd ../connectors && "$python" -B -m oddot_connectors.oddot.pack "$runtime")
/usr/bin/xcodebuild -project "$stage/Oddot.xcodeproj" -scheme Oddot -configuration "$configuration" \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" -quiet ARCHS="$(uname -m)" build
app="$derived/Build/Products/$configuration/Oddot.app"
/usr/bin/codesign --verify --deep --strict "$app"
# SwiftUI's overlay alone can fail during player metadata initialization in Release.
linked="$(xcrun otool -L "$app/Contents/MacOS/Oddot")"
if ! grep -Fq '/AVKit.framework/' <<< "$linked"; then
  echo 'Missing native AVKit dependency in Oddot' >&2
  exit 1
fi
resources="$app/Contents/Resources"
test -d "$resources/Guides"
/usr/bin/python3 -B Tools/project.py --check-styles "$resources/Styles"
test -s "$resources/$ODDOT_EDITION.json"
[[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" = \
   "$(/usr/bin/plutil -extract bundleID raw "$resources/$ODDOT_EDITION.json")" ]]
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw "$app/Contents/Info.plist")" = Oddot ]]
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw "$resources/en.lproj/InfoPlist.strings")" = Oddot ]]
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw "$resources/zh-Hans.lproj/InfoPlist.strings")" = 奇异点 ]]
if [[ "$configuration" = Release ]]; then
  /usr/bin/python3 ../connectors/tools/check_distribution.py "$app"
  /usr/bin/python3 ../connectors/tools/check_runtime_dependencies.py "$app"
fi
echo "$app"
