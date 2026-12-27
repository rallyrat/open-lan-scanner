#!/usr/bin/env bash
# Checks that this Mac can produce a Developer ID release. Changes nothing and uploads nothing.
#
# Usage: SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" NOTARY_PROFILE=<profile> \
#          ./Scripts/release-preflight.sh [--check-notary]
#
# --check-notary asks Apple whether the stored profile is valid. It submits nothing.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
SIGN_IDENTITY="${SIGN_IDENTITY:-}"
NOTARY_PROFILE="${NOTARY_PROFILE:-}"
KEYCHAIN_PATH="${KEYCHAIN_PATH:-}"
CHECK_NOTARY=0
case "${1:-}" in
  --check-notary) CHECK_NOTARY=1 ;;
  "") ;;
  *) echo "error: unknown argument: $1" >&2; exit 2 ;;
esac

failures=0
ok()   { echo "  ok    $*"; }
fail() { echo "  FAIL  $*" >&2; failures=$((failures + 1)); }

echo "==> Tools"
for tool in codesign notarytool stapler actool; do
  if xcrun --find "$tool" >/dev/null 2>&1; then ok "$tool"; else fail "$tool not found. Install full Xcode or set DEVELOPER_DIR."; fi
done

echo "==> Project"
VERSION="$(tr -d '[:space:]' < "$ROOT/VERSION")"
PLIST_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$ROOT/App/Info.plist")"
if [[ "$VERSION" == "$PLIST_VERSION" ]]; then ok "version $VERSION"; else fail "VERSION is $VERSION but Info.plist says $PLIST_VERSION"; fi
if grep -q "^## \[$VERSION\] - [0-9]" "$ROOT/CHANGELOG.md"; then ok "dated changelog entry"; else fail "CHANGELOG.md has no dated entry for $VERSION"; fi
if plutil -lint "$ROOT/App/OpenLANScanner.entitlements" >/dev/null 2>&1; then ok "entitlements"; else fail "App/OpenLANScanner.entitlements is missing or invalid"; fi
if [[ -z "$(git -C "$ROOT" status --porcelain 2>/dev/null)" ]]; then ok "clean working tree"; else fail "uncommitted changes. Release builds must match a commit."; fi

# shellcheck source=/dev/null
source "$ROOT/App/updates.env"
if [[ "$UPDATE_FEED_URL" == https://* && -n "$UPDATE_PUBLIC_KEY" ]]; then ok "update feed $UPDATE_FEED_URL"; else fail "App/updates.env needs an HTTPS feed and a public key"; fi

echo "==> Signing identity"
# find-identity -v lists only unexpired, trusted certificates whose private key is present.
IDENTITIES="$(security find-identity -v -p codesigning ${KEYCHAIN_PATH:+"$KEYCHAIN_PATH"} 2>/dev/null | grep 'Developer ID Application:' || true)"
if [[ -z "$IDENTITIES" ]]; then
  fail "no valid Developer ID Application certificate with its private key. See Docs/DISTRIBUTION.md."
elif [[ -z "$SIGN_IDENTITY" ]]; then
  fail "SIGN_IDENTITY is not set. Available:"
  echo "$IDENTITIES" >&2
elif grep -qF -- "$SIGN_IDENTITY" <<<"$IDENTITIES"; then
  ok "$SIGN_IDENTITY"
else
  fail "SIGN_IDENTITY does not match a valid Developer ID Application certificate: $SIGN_IDENTITY"
fi

echo "==> Notarization profile"
if [[ -z "$NOTARY_PROFILE" ]]; then
  fail "NOTARY_PROFILE is not set. Create one with: xcrun notarytool store-credentials <profile>"
elif [[ "$CHECK_NOTARY" == "1" ]]; then
  if xcrun notarytool history --keychain-profile "$NOTARY_PROFILE" ${KEYCHAIN_PATH:+--keychain "$KEYCHAIN_PATH"} >/dev/null 2>&1; then
    ok "Apple accepted profile $NOTARY_PROFILE"
  else
    fail "Apple did not accept profile $NOTARY_PROFILE, or the network is unavailable"
  fi
else
  ok "$NOTARY_PROFILE (name only; use --check-notary to verify it with Apple)"
fi

if ((failures > 0)); then
  echo "==> Not ready: $failures problem(s)" >&2
  exit 1
fi
echo "==> Ready to build a Developer ID release"
