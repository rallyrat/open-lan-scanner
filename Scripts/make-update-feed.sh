#!/usr/bin/env bash
# Writes the signed update feed for the ZIP in dist/ to dist/appcast.xml. Uploads nothing.
#
# The signing key comes from the login Keychain (account "open-lan-scanner"). macOS may ask before
# letting this script use it. CHANNEL=beta offers the version only to people who asked for betas.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST="${DIST_DIR:-$ROOT/dist}"
BUILD_PATH="${BUILD_PATH:-/tmp/open-lan-scanner-build}"
TOOLS="$BUILD_PATH/artifacts/sparkle/Sparkle/bin"
ACCOUNT="${SPARKLE_ACCOUNT:-open-lan-scanner}"
REPO_URL="https://github.com/rallyrat/open-lan-scanner"
# shellcheck source=/dev/null
source "$ROOT/App/updates.env"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
SUMMARY="$ROOT/Docs/releases/$VERSION-summary.md"
fail() { echo "error: $*" >&2; exit 1; }

ZIP=("$DIST/OpenLANScanner-$VERSION-"*.zip)
[[ ${#ZIP[@]} -eq 1 && -f "${ZIP[0]}" ]] || fail "expected one OpenLANScanner-$VERSION ZIP in $DIST"
[[ -s "$SUMMARY" ]] || fail "missing $SUMMARY"
[[ "$("$TOOLS/generate_keys" --account "$ACCOUNT" -p)" == "$UPDATE_PUBLIC_KEY" ]] \
  || fail "the Keychain key does not match App/updates.env"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/ols-feed.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

# Start from the live feed, so earlier entries and channels are kept. 404 means there is none yet.
STATUS="$(curl -sS --proto '=https' --max-time 30 -o "$WORK/live.xml" -w '%{http_code}' "$UPDATE_FEED_URL" || true)"
case "$STATUS" in
  200)
    "$TOOLS/sign_update" --verify --account "$ACCOUNT" "$WORK/live.xml" >/dev/null || fail "the live feed has a bad signature"
    mv "$WORK/live.xml" "$WORK/appcast.xml" ;;
  404) rm -f "$WORK/live.xml"; echo "    no live feed yet; starting a new one" ;;
  *) fail "could not read the live feed (HTTP ${STATUS:-none})" ;;
esac

NAME="$(basename "${ZIP[0]}")"
cp "${ZIP[0]}" "$WORK/$NAME"
SIZE="$(python3 -c 'import os, sys; print(f"{os.path.getsize(sys.argv[1]) / 1e6:.1f} MB")' "${ZIP[0]}")"
{
  echo "**Version $VERSION** · $(LC_ALL=en_GB.UTF-8 date '+%-d %B %Y') · $SIZE · [View on GitHub]($REPO_URL/releases/tag/v$VERSION)"
  echo
  cat "$SUMMARY"
} > "$WORK/${NAME%.zip}.md"

OPTIONS=()
if [[ -n "${CHANNEL:-}" ]]; then OPTIONS=(--channel "$CHANNEL"); fi
"$TOOLS/generate_appcast" --account "$ACCOUNT" --embed-release-notes --maximum-deltas 0 \
  --download-url-prefix "$REPO_URL/releases/download/v$VERSION/" ${OPTIONS[@]+"${OPTIONS[@]}"} "$WORK" >/dev/null

"$TOOLS/sign_update" --verify --account "$ACCOUNT" "$WORK/appcast.xml" >/dev/null || fail "the new feed has a bad signature"
"$ROOT/Scripts/check-update-feed.py" "$WORK/appcast.xml" --version "$VERSION" --archive "${ZIP[0]}"
cp "$WORK/appcast.xml" "$DIST/appcast.xml"
echo "==> Created $DIST/appcast.xml"
