#!/bin/bash
# Stage verified releases inside the repository. Never install or launch them.
set -euo pipefail
cd "$(dirname "$0")/../.."
DEVELOPER_DIR="$(bash macOS/Tools/developer-dir.sh)"
export DEVELOPER_DIR
: "${ODDOT_NOTARY_PROFILE:?Set the notarytool Keychain profile for production releases}"
dist="$PWD/dist"
[[ ! -L "$dist" ]] || { echo "Refusing linked output directory $dist" >&2; exit 1; }
mkdir -p "$dist"
stage="$(mktemp -d "$dist/.oddot.XXXXXX")"
trap 'rm -rf "$stage"' EXIT

for edition in codex deepseek; do
  echo "Building $edition"
  ODDOT_EDITION="$edition" CONFIGURATION=Release bash macOS/build.sh | tee "$stage/build.log"
  built="$(tail -n 1 "$stage/build.log")"
  [[ "$built" = "$PWD/macOS/.build/Derived-$edition/Build/Products/Release/Oddot.app" ]]
  output="$dist/$edition"
  [[ ! -L "$output" && ! -L "$output/Oddot.app" ]] || { echo "Refusing linked output $output" >&2; exit 1; }
  mkdir -p "$stage/$edition" "$output"
  app="$stage/$edition/Oddot.app"
  /usr/bin/ditto --norsrc --noextattr "$built" "$app"
  /usr/bin/codesign --verify --deep --strict "$app"
  # The publisher includes the distribution audit and an independent
  # source comparison. Never ship a ZIP our update channel would reject.
  ODDOT_EDITION="$edition" bash macOS/Tools/publish-update.sh check "$app"
  /usr/bin/python3 -B macOS/Tools/notarize-release.py "$app" "$PWD/macOS/.build/notary"
  ODDOT_EDITION="$edition" bash macOS/Tools/publish-update.sh check "$app"
  /usr/bin/python3 connectors/tools/check_runtime_dependencies.py "$app"
  cmp "editions/$edition.json" "$app/Contents/Resources/$edition.json"
  info="$app/Contents/Info.plist"
  version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw "$info")"
  build="$(/usr/bin/plutil -extract CFBundleVersion raw "$info")"
  arch="$(xcrun lipo -archs "$app/Contents/MacOS/Oddot")"
  [[ "$arch" = arm64 ]] || { echo "The bundled runtime requires arm64, found $arch" >&2; exit 1; }
  archive="Oddot-$version-$build-$edition-macOS-$arch.zip"
  (
    cd "$stage/$edition"
    /usr/bin/ditto -c -k --keepParent --norsrc --noextattr Oddot.app "$archive"
    /usr/bin/shasum -a 256 "$archive" > "$archive.sha256"
    /usr/bin/shasum -a 256 -c "$archive.sha256"
  )
  /usr/bin/python3 connectors/tools/check_distribution.py "$stage/$edition/$archive"
  verify="$stage/verify-$edition"
  /usr/bin/ditto -x -k "$stage/$edition/$archive" "$verify"
  xcrun stapler validate "$verify/Oddot.app"
  /usr/sbin/spctl --assess --type execute "$verify/Oddot.app"
  # Swap only this script's verified artifacts, keeping unrelated files in dist.
  if [[ -d "$output/Oddot.app" ]]; then
    mv "$output/Oddot.app" "$stage/$edition.previous.app"
  fi
  mv "$app" "$stage/$edition/$archive" "$stage/$edition/$archive.sha256" "$output/"
  echo "$output/$archive"
done
