#!/usr/bin/env bash
# Builds, signs, notarizes, staples, and verifies a Developer ID release in dist/.
# Uploads the app and DMG to Apple's notary service. Publishes nothing.
#
# Usage: SIGN_IDENTITY=... NOTARY_PROFILE=... CONFIRM_APPLE_UPLOAD=yes ./Scripts/notarize-release.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"

"$ROOT/Scripts/release-preflight.sh" --check-notary

if [[ "${CONFIRM_APPLE_UPLOAD:-}" != "yes" ]]; then
  echo "error: this uploads the app to Apple. Set CONFIRM_APPLE_UPLOAD=yes to continue." >&2
  exit 1
fi

# A Developer ID build always gets the production update feed.
# shellcheck source=/dev/null
source "$ROOT/App/updates.env"
export UPDATE_FEED_URL UPDATE_PUBLIC_KEY

DIST="${DIST_DIR:-$ROOT/dist}"
APP="$DIST/OpenLANScanner.app"
NOTARY_ARGS=(--keychain-profile "$NOTARY_PROFILE")
if [[ -n "${KEYCHAIN_PATH:-}" ]]; then NOTARY_ARGS+=(--keychain "$KEYCHAIN_PATH"); fi
WORK="$(mktemp -d "${TMPDIR:-/tmp}/ols-notary.XXXXXX")"
trap 'rm -rf -- "$WORK"' EXIT

# "--wait" can exit 0 for a rejected submission, so the status itself must be Accepted.
notarize() {
  local file="$1" result="$WORK/result.plist" status id
  echo "==> Notarizing $(basename "$file")"
  xcrun notarytool submit "$file" "${NOTARY_ARGS[@]}" --wait --output-format plist > "$result"
  status="$(/usr/libexec/PlistBuddy -c 'Print :status' "$result")"
  id="$(/usr/libexec/PlistBuddy -c 'Print :id' "$result")"
  echo "    $status ($id)"
  if [[ "$status" != "Accepted" ]]; then
    xcrun notarytool log "$id" "${NOTARY_ARGS[@]}" >&2 || true
    return 1
  fi
}

# 1. App: sign, notarize, staple.
"$ROOT/Scripts/build-app.sh"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$WORK/OpenLANScanner.zip"
notarize "$WORK/OpenLANScanner.zip"
xcrun stapler staple "$APP"

# 2. ZIP and DMG are both made from the stapled app; package-release.sh also signs the DMG.
SKIP_BUILD=1 "$ROOT/Scripts/package-release.sh"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
ARCH_LABEL="$(sed -n 's/^ARCH_LABEL=//p' "$DIST/build-metadata.txt")"
DMG="$DIST/OpenLANScanner-$VERSION-$ARCH_LABEL.dmg"
notarize "$DMG"
xcrun stapler staple "$DMG"

# 3. Stapling changed the DMG, so checksums come last.
DIST_DIR="$DIST" "$ROOT/Scripts/regenerate-checksums.sh"
DIST_DIR="$DIST" "$ROOT/Scripts/verify-release.sh"
