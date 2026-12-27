#!/usr/bin/env bash
# Export README screenshots from the real app UI using explicit demo data.
# Activation is opt-in only (--demo-ui). No live network probes are sent.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
BUILD_PATH="${BUILD_PATH:-/tmp/open-lan-scanner-build}"
# --all DIR writes every captured state instead of the README set.
ALL=0
if [[ "${1:-}" == "--all" ]]; then ALL=1; shift; : "${1:?--all needs a directory}"; fi
OUT="${1:-$ROOT/Docs/assets}"
STAGING="$(mktemp -d "${TMPDIR:-/tmp}/ols-demo-screenshots.XXXXXX")"
trap 'rm -rf -- "$STAGING"; defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true' EXIT
# A separate app and bundle ID keep dist/ and the installed app's settings untouched.
export DIST_DIR="$STAGING/app" BUNDLE_ID="org.openlanscanner.screenshots"

# Shows the update settings as in a release build. The feed address leads nowhere, and checks stay off.
# shellcheck source=/dev/null
source "$ROOT/App/updates.env"
export UPDATE_PUBLIC_KEY UPDATE_FEED_URL="http://127.0.0.1:9/appcast.xml"
defaults write "$BUNDLE_ID" SUEnableAutomaticChecks -bool NO

cd "$ROOT"
mkdir -p "$OUT"

echo "==> Building app"
./Scripts/build-app.sh

APP="$DIST_DIR/OpenLANScanner.app"
test -x "$APP/Contents/MacOS/OpenLANScanner"

echo "==> Launching demo UI export → $STAGING"
"$APP/Contents/MacOS/OpenLANScanner" --demo-ui --demo-updates --export-screenshots "$STAGING"

test -f "$STAGING/EXPORT_DONE"
save() { # captured name, output name
  test -s "$STAGING/$1"
  sips -s format png "$STAGING/$1" --out "$OUT/$2" >/dev/null
  echo "    wrote $OUT/$2"
}
if [[ "$ALL" == "1" ]]; then
  for file in "$STAGING"/*.png; do save "$(basename "$file")" "$(basename "$file")"; done
else
  save 01-main-results.png 01-main-results.png
  save 02-inspector-actions.png 02-inspector-actions.png
  save 03-favorites-dark.png 03-favorites-dark.png
  save 10-main-dark.png 04-main-dark.png
  save 33-offline.png 05-offline-filter.png
  save 35-vendor-filter.png 06-vendor-filter.png
  save 40-settings-updates.png 07-settings-updates.png
  save 40-settings-vendor-database.png 08-settings-vendor-database.png
fi

echo "==> Demo screenshots ready in $OUT"
