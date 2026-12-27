#!/usr/bin/env bash
# End-to-end update test. Builds two versions of the app, signs a private feed with a throwaway key,
# serves it on this Mac only, and lets the older app update itself. Then checks that bad updates are refused.
#
# Everything is temporary: its own bundle ID, key, folder, and port. The apps run in demo mode, so real
# scans, favorites, and settings are not opened. Publishes nothing.
#
# Usage: ./Scripts/test-updates.sh [--keep DIR]
#   --keep DIR   Build into DIR and leave the test builds, key, and feed there for a manual test.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export BUILD_PATH="${BUILD_PATH:-/tmp/open-lan-scanner-build}"
export BUNDLE_ID="org.openlanscanner.updatetest"
KEEP=""
if [[ "${1:-}" == "--keep" ]]; then KEEP="${2:?--keep needs a directory}"; fi
if [[ -n "$KEEP" ]]; then mkdir -p "$KEEP"; WORK="$(cd "$KEEP" && pwd)"; else WORK="$(mktemp -d "${TMPDIR:-/tmp}/ols-update-test.XXXXXX")"; fi
FEED="$WORK/feed"
LOG="$WORK/server.log"
APP="$WORK/installed/OpenLANScanner.app"
PORT="$(python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
SERVER=""
RUNNING=""
failures=0

cleanup() {
  if [[ -n "$RUNNING" ]]; then kill "$RUNNING" 2>/dev/null || true; fi
  if [[ -n "$SERVER" ]]; then kill "$SERVER" 2>/dev/null || true; fi
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  if [[ -z "$KEEP" ]]; then rm -rf -- "$WORK" "$HOME/Library/Caches/$BUNDLE_ID"; fi
}
trap cleanup EXIT

# --- Build ---------------------------------------------------------------------------------------
new_key() { # Writes a private key file and prints the public key.
  swift - "$1" <<'SWIFT'
import CryptoKit
import Foundation
let key = Curve25519.Signing.PrivateKey()
let file = CommandLine.arguments[1]
FileManager.default.createFile(atPath: file, contents: key.rawRepresentation.base64EncodedData(), attributes: [.posixPermissions: 0o600])
print(key.publicKey.rawRepresentation.base64EncodedString())
SWIFT
}
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
UPDATE_PUBLIC_KEY="$(new_key "$WORK/key")"
new_key "$WORK/other-key" >/dev/null
export UPDATE_PUBLIC_KEY UPDATE_FEED_URL="http://127.0.0.1:$PORT/appcast.xml"

build() { # version, build number
  VERSION="$1" BUILD_NUMBER="$2" DIST_DIR="$WORK/$1" "$ROOT/Scripts/build-app.sh" > "$WORK/build-$1.log" 2>&1 \
    || { tail -20 "$WORK/build-$1.log" >&2; exit 1; }
  ditto -c -k --norsrc --noextattr --keepParent "$WORK/$1/OpenLANScanner.app" "$WORK/OpenLANScanner-$1.zip"
}
echo "==> Building 9.0.0 and 9.0.1 for a private feed"
build 9.0.0 9000
build 9.0.1 9001
TOOLS="$BUILD_PATH/artifacts/sparkle/Sparkle/bin"

make_feed() { # version, key file, extra generate_appcast options
  local version="$1" key="$2"
  shift 2
  rm -rf "$FEED"
  mkdir -p "$FEED"
  cp "$WORK/OpenLANScanner-$version.zip" "$FEED/"
  printf '# Open LAN Scanner %s\n\n- Test notes\n' "$version" > "$FEED/OpenLANScanner-$version.md"
  "$TOOLS/generate_appcast" --ed-key-file "$key" --embed-release-notes --maximum-deltas 0 \
    --download-url-prefix "http://127.0.0.1:$PORT/" "$@" "$FEED" >/dev/null
}

start_server() {
  mkdir -p "$FEED"
  # The subshell keeps the server's folder fixed while make_feed replaces its contents.
  python3 -u -c '
import functools, http.server, sys
handler = functools.partial(http.server.SimpleHTTPRequestHandler, directory=sys.argv[2])
http.server.ThreadingHTTPServer(("127.0.0.1", int(sys.argv[1])), handler).serve_forever()' "$PORT" "$FEED" 2>> "$LOG" &
  SERVER=$!
}

# --- Run -----------------------------------------------------------------------------------------
requested() { grep -q "GET /$1" "$LOG"; }
installed() { /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist" 2>/dev/null || true; }

run_app() { # installed version, beta (0 or 1), file to wait for
  local wait_for="$3"
  rm -rf "$WORK/installed"
  mkdir -p "$WORK/installed"
  ditto "$WORK/$1/OpenLANScanner.app" "$APP"
  defaults delete "$BUNDLE_ID" >/dev/null 2>&1 || true
  defaults write "$BUNDLE_ID" SUEnableAutomaticChecks -bool YES
  defaults write "$BUNDLE_ID" SUAutomaticallyUpdate -bool YES
  if [[ "$2" == "1" ]]; then defaults write "$BUNDLE_ID" ols.updates.beta -bool YES; fi
  : > "$LOG"
  "$APP/Contents/MacOS/OpenLANScanner" --demo-ui --demo-updates >/dev/null 2>&1 &
  RUNNING=$!
  for _ in $(seq 40); do
    if [[ -z "$wait_for" ]] || requested "$wait_for"; then break; fi
    sleep 0.25
  done
  sleep 4 # Verify, extract, and hand over to the installer, which waits for the app to quit.
  if kill -0 "$RUNNING" 2>/dev/null; then ALIVE=1; else ALIVE=0; fi
  kill "$RUNNING" 2>/dev/null || true
  wait "$RUNNING" 2>/dev/null || true
  RUNNING=""
}

expect() { # description, expected version, "downloads" or "ignores", archive
  local got="" want="$2" problem="" tries=8
  # An archive that arrived could still be installed, so watch those longer.
  if [[ "$3" == "downloads" ]]; then tries=24; fi
  for _ in $(seq "$tries"); do
    got="$(installed)"
    if [[ "$got" == "$want" && "$want" == "$UPDATED" ]]; then break; fi
    sleep 0.25
  done
  [[ "$got" == "$want" ]] || problem="installed version is '$got', expected $want"
  [[ "$ALIVE" == "1" ]] || problem="${problem:+$problem; }the app quit by itself"
  codesign --verify --deep --strict "$APP" 2>/dev/null || problem="${problem:+$problem; }signature is broken"
  case "$3" in
    downloads) requested "$4" || problem="${problem:+$problem; }the archive was never requested" ;;
    ignores) if requested "$4"; then problem="${problem:+$problem; }the archive was downloaded"; fi
             requested appcast.xml || problem="${problem:+$problem; }the feed was never read" ;;
  esac
  if [[ -z "$problem" ]]; then echo "  ok    $1"; else echo "  FAIL  $1: $problem" >&2; failures=$((failures + 1)); fi
}
UPDATED=9.0.1
OLD=OpenLANScanner-9.0.0.zip
NEW=OpenLANScanner-9.0.1.zip

start_server
echo "==> Updating"
make_feed 9.0.1 "$WORK/key"
run_app 9.0.0 0 "$NEW"
expect "a signed update is downloaded, verified, and installed" 9.0.1 downloads "$NEW"

make_feed 9.0.1 "$WORK/key" --channel beta
run_app 9.0.0 1 "$NEW"
expect "a beta reaches someone who asked for betas" 9.0.1 downloads "$NEW"

echo "==> Refusing"
run_app 9.0.0 0 appcast.xml
expect "a beta is not offered to anyone else" 9.0.0 ignores "$NEW"

make_feed 9.0.1 "$WORK/key"
# Same size, one changed byte.
python3 - "$FEED/$NEW" <<'PY'
import sys
with open(sys.argv[1], "r+b") as f:
    f.seek(200_000); b = f.read(1); f.seek(200_000); f.write(bytes([b[0] ^ 0xFF]))
PY
run_app 9.0.0 0 "$NEW"
expect "an altered archive" 9.0.0 downloads "$NEW"

make_feed 9.0.1 "$WORK/key"
OTHER="$("$TOOLS/sign_update" -p --ed-key-file "$WORK/other-key" "$FEED/$NEW")"
sed -i '' -E "s#sparkle:edSignature=\"[^\"]+\"#sparkle:edSignature=\"$OTHER\"#" "$FEED/appcast.xml"
"$TOOLS/sign_update" --ed-key-file "$WORK/key" "$FEED/appcast.xml" >/dev/null
grep -qF "$OTHER" "$FEED/appcast.xml"
run_app 9.0.0 0 "$NEW"
expect "an intact archive signed with another key" 9.0.0 downloads "$NEW"

make_feed 9.0.1 "$WORK/key"
sed -i '' 's/Test notes/Changed notes/' "$FEED/appcast.xml"
grep -q 'Changed notes' "$FEED/appcast.xml"
run_app 9.0.0 0 appcast.xml
expect "an altered feed" 9.0.0 ignores "$NEW"

make_feed 9.0.1 "$WORK/key"
sed -i '' '/sparkle-signatures/,$d' "$FEED/appcast.xml"
run_app 9.0.0 0 appcast.xml
expect "a feed without a signature" 9.0.0 ignores "$NEW"

make_feed 9.0.1 "$WORK/key"
"$TOOLS/sign_update" --ed-key-file "$WORK/other-key" "$FEED/appcast.xml" >/dev/null
run_app 9.0.0 0 appcast.xml
expect "a feed signed with another key" 9.0.0 ignores "$NEW"

make_feed 9.0.0 "$WORK/key"
run_app 9.0.1 0 appcast.xml
UPDATED=none expect "an older version" 9.0.1 ignores "$OLD"

kill "$SERVER"; wait "$SERVER" 2>/dev/null || true; SERVER=""
run_app 9.0.0 0 ""
expect "no connection: the app keeps running" 9.0.0 offline ""

if ((failures > 0)); then echo "==> Update test failed: $failures problem(s)" >&2; exit 1; fi
echo "==> Update test passed"
if [[ -n "$KEEP" ]]; then make_feed 9.0.1 "$WORK/key"; echo "Kept in $WORK. The feed belongs on port $PORT."; fi
