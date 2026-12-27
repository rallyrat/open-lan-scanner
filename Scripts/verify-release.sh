#!/usr/bin/env bash
# Verifies notarized artifacts in dist/ the way a downloader's Mac would. Read-only.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
DIST="${DIST_DIR:-$ROOT/dist}"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ols-verify.XXXXXX")"
MOUNT="$WORK/dmg"
cleanup() {
  hdiutil detach "$MOUNT" >/dev/null 2>&1 || true
  rm -rf -- "$WORK"
}
trap cleanup EXIT

check_app() {
  local app="$1" details entitlements part plist="$1/Contents/Info.plist"
  echo "==> $2"
  codesign --verify --deep --strict --verbose=2 "$app"
  details="$(codesign -dv --verbose=4 "$app" 2>&1)"
  grep -q '^Authority=Developer ID Application:' <<<"$details" || { echo "error: not signed with Developer ID" >&2; exit 1; }
  grep -Eq 'flags=0x[0-9a-f]+\([^)]*runtime' <<<"$details" || { echo "error: hardened runtime is off" >&2; exit 1; }
  grep -q '^Timestamp=' <<<"$details" || { echo "error: no secure timestamp" >&2; exit 1; }
  entitlements="$(codesign -d --entitlements - --xml "$app" 2>/dev/null)"
  grep -q 'com.apple.security.automation.apple-events' <<<"$entitlements" \
    || { echo "error: Apple Events entitlement missing; SSH and Ping would fail" >&2; exit 1; }
  # The updater runs outside the app, so its parts need the same signature.
  for part in Autoupdate Updater.app .; do
    details="$(codesign -dv --verbose=4 "$app/Contents/Frameworks/Sparkle.framework/Versions/B/$part" 2>&1)"
    grep -q '^Authority=Developer ID Application:' <<<"$details" && grep -Eq 'flags=0x[0-9a-f]+\([^)]*runtime' <<<"$details" \
      || { echo "error: Sparkle's $part is not signed for distribution" >&2; exit 1; }
  done
  # Exactly the production identity and feed, and no exception from HTTPS left over from a test build.
  # shellcheck source=/dev/null
  source "$ROOT/App/updates.env"
  [[ "$(plutil -extract CFBundleIdentifier raw "$plist")" == "org.openlanscanner.app" ]] || { echo "error: wrong bundle ID" >&2; exit 1; }
  [[ "$(plutil -extract SUFeedURL raw "$plist")" == "$UPDATE_FEED_URL" && "$UPDATE_FEED_URL" == https://* ]] || { echo "error: wrong update feed" >&2; exit 1; }
  [[ "$(plutil -extract SUPublicEDKey raw "$plist")" == "$UPDATE_PUBLIC_KEY" ]] || { echo "error: wrong update key" >&2; exit 1; }
  [[ "$(plutil -extract SURequireSignedFeed raw "$plist")" == "true" ]] || { echo "error: the update feed need not be signed" >&2; exit 1; }
  if plutil -extract NSAppTransportSecurity xml1 -o - "$plist" >/dev/null 2>&1; then echo "error: insecure connections are allowed" >&2; exit 1; fi
  xcrun stapler validate "$app"
  spctl --assess --type execute --verbose=2 "$app"
}

ZIP=("$DIST/OpenLANScanner-$VERSION-"*.zip)
DMG=("$DIST/OpenLANScanner-$VERSION-"*.dmg)
for file in "${ZIP[0]}" "${DMG[0]}"; do
  [[ -f "$file" ]] || { echo "error: missing $file" >&2; exit 1; }
done

echo "==> Checksums"
(cd "$DIST" && shasum -a 256 -c SHA256SUMS.txt)

mkdir -p "$WORK/zip" "$MOUNT"
ditto -x -k "${ZIP[0]}" "$WORK/zip"
check_app "$WORK/zip/OpenLANScanner.app" "App inside ZIP"

echo "==> DMG"
codesign --verify --verbose=2 "${DMG[0]}"
xcrun stapler validate "${DMG[0]}"
spctl --assess --type open --context context:primary-signature --verbose=2 "${DMG[0]}"
hdiutil attach "${DMG[0]}" -readonly -nobrowse -mountpoint "$MOUNT" >/dev/null
check_app "$MOUNT/OpenLANScanner.app" "App inside DMG"

echo "==> Verified. Finish with the clean-Mac check in Docs/DISTRIBUTION.md."
