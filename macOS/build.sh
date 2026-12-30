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
# The Xcode CLI intermediate is local only. Seal from the inside out after
# resource preparation. Release output must pass the Developer ID checks below.
signing=(CODE_SIGN_IDENTITY=-)
if [[ "$configuration" = Release ]]; then
  signing=(CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
fi
/usr/bin/xcodebuild -project "$stage/Oddot.xcodeproj" -scheme Oddot -configuration "$configuration" \
  -destination "platform=macOS,arch=$(uname -m)" -derivedDataPath "$derived" -quiet ARCHS="$(uname -m)" "${signing[@]}" build
app="$derived/Build/Products/$configuration/Oddot.app"
if [[ "$configuration" = Release ]]; then
  /usr/bin/python3 -B Tools/release-signing.py sign "$app"
fi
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
en=Oddot; zh=奇异点
if [[ "$configuration" = Release ]]; then
  if [[ "$ODDOT_EDITION" = deepseek ]]; then en=奇异点; else zh=Oddot; fi
fi
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw "$resources/en.lproj/InfoPlist.strings")" = "$en" ]]
[[ "$(/usr/bin/plutil -extract CFBundleDisplayName raw "$resources/zh-Hans.lproj/InfoPlist.strings")" = "$zh" ]]
if [[ "$configuration" = Release ]]; then
  /usr/bin/python3 ../connectors/tools/check_distribution.py "$app"
  /usr/bin/python3 ../connectors/tools/check_runtime_dependencies.py "$app"
fi
echo "$app"
