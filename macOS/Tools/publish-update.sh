#!/bin/bash
set -euo pipefail
umask 077
root="$(cd "$(dirname "$0")"/.. && pwd -P)"
export DEVELOPER_DIR="$(bash "$root/Tools/developer-dir.sh")"
work="$(mktemp -d "${TMPDIR:-/tmp}/oddot-publisher.XXXXXXXX")"
trap '/bin/rm "$work/publisher" 2>/dev/null || true; /bin/rmdir "$work" 2>/dev/null || true' EXIT
types=()
case "${1:-}" in
  init) types=(-D INITIALIZE_KEY) ;;
  check|publish)
    app="${2:?Missing path to Oddot.app}"
    bundle="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
    case "$bundle" in
      local.oddot.desktop) edition=codex; flag=ODDOT_EDITION_CODEX ;;
      local.oddot.desktop.deepseek) edition=deepseek; flag=ODDOT_EDITION_DEEPSEEK ;;
      *) echo "Unexpected app identity" >&2; exit 1 ;;
    esac
    if [[ "${ODDOT_EDITION:-$edition}" != "$edition" ]]; then
      echo "ODDOT_EDITION does not match the app identity" >&2
      exit 1
    fi
    cmp "$root/../editions/$edition.json" "$app/Contents/Resources/$edition.json"
    types=(-D "$flag" "$root/Oddot/OddotEdition.swift" "$root/Oddot/ReleaseFeed.swift")
    /usr/bin/python3 "$root/../connectors/tools/check_distribution.py" "$app"
    # A worktree may use the locked interpreter in the main checkout.
    python="$root/../connectors/.venv/bin/python"
    if [[ ! -x "$python" ]] && common="$(git -C "$root" rev-parse --path-format=absolute --git-common-dir 2>/dev/null)"; then
      python="$(dirname "$common")/connectors/.venv/bin/python"
    fi
    runtime="$root/.build/Connector"
    if [[ "$edition" = deepseek ]]; then runtime="$root/.build/deepseek/.build/Connector"; fi
    (cd "$root/../connectors" && "$python" -B -m oddot_connectors.oddot.pack "$runtime")
    # inspectRelease compares this freshly packed runtime, including native signatures.
    ;;
  *) echo 'Usage: publish-update.sh init | check /path/to/Oddot.app | publish /path/to/Oddot.app [notes.txt]' >&2; exit 64 ;;
esac
/usr/bin/xcrun swiftc -parse-as-library -swift-version 5 "$root/Tools/publish-update.swift" "${types[@]}" -o "$work/publisher"
"$work/publisher" "$root/Resources/UpdatePublicKey.txt" "$@"
