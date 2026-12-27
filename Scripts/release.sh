#!/usr/bin/env bash
# Prepares, verifies, and publishes one release. Stops at the first problem, before anything is public.
#
#   ./Scripts/release.sh 0.3.0 --dry-run   Everything that needs no account: tests, builds, the update
#                                          test, archives, and the feed. Ad-hoc signed. Uploads nothing.
#   ./Scripts/release.sh 0.3.0             The real release. Needs SIGN_IDENTITY, NOTARY_PROFILE, and
#                                          "gh auth login". Asks before uploading to Apple and before
#                                          publishing on GitHub.
#
# Options: --prerelease publishes a beta: a GitHub pre-release, offered only to people who chose betas.
# UNIVERSAL=1 builds for Apple Silicon and Intel. See Docs/DISTRIBUTION.md.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
export BUILD_PATH="${BUILD_PATH:-/tmp/open-lan-scanner-build}"
export DIST_DIR="${DIST_DIR:-$ROOT/dist}"
REPO="rallyrat/open-lan-scanner"
VERSION=""
DRY_RUN=0
PRERELEASE=0
for argument in "$@"; do
  case "$argument" in
    --dry-run) DRY_RUN=1 ;;
    --prerelease) PRERELEASE=1 ;;
    -h|--help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    [0-9]*) VERSION="$argument" ;;
    *) echo "error: unknown argument: $argument" >&2; exit 2 ;;
  esac
done
fail() { echo "error: $*" >&2; exit 1; }
stage() { echo; echo "==> [$1/10] $2"; }
confirm() { # question, exact answer
  local answer=""
  read -r -p "$1 Type \"$2\" to continue: " answer
  [[ "$answer" == "$2" ]] || fail "stopped. Nothing was published."
}
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "usage: ./Scripts/release.sh X.Y.Z [--dry-run] [--prerelease]"
TAG="v$VERSION"
mkdir -p "$BUILD_PATH" "$DIST_DIR"
if [[ "$PRERELEASE" == "1" ]]; then export CHANNEL=beta; fi

stage 1 "Version, notes, and repository"
[[ "$(tr -d '[:space:]' < VERSION)" == "$VERSION" ]] || fail "VERSION does not say $VERSION"
BUILD_NUMBER="$(tr -d '[:space:]' < BUILD_NUMBER)"
[[ "$BUILD_NUMBER" =~ ^[0-9]+$ ]] || fail "BUILD_NUMBER is not a whole number"
export BUILD_NUMBER
for file in "Docs/releases/$VERSION.md" "Docs/releases/$VERSION-summary.md"; do [[ -s "$file" ]] || fail "missing $file"; done
grep -q "^## \[$VERSION\] - [0-9]" CHANGELOG.md || fail "CHANGELOG.md has no dated entry for $VERSION"
# Every earlier tag must have a lower build number, or its users would never be offered this one.
while read -r tag; do
  [[ "$tag" == "$TAG" ]] && continue
  earlier="$(git show "$tag:BUILD_NUMBER" 2>/dev/null | tr -d '[:space:]' || true)"
  if [[ -n "$earlier" ]] && ((BUILD_NUMBER <= earlier)); then fail "build $BUILD_NUMBER is not higher than build $earlier of $tag"; fi
done < <(git tag -l 'v*')
echo "    $VERSION (build $BUILD_NUMBER)"
if [[ "$DRY_RUN" == "0" ]]; then
  [[ -z "$(git status --porcelain)" ]] || fail "uncommitted changes. A release must match a commit."
  [[ "$(git branch --show-current)" == "main" ]] || fail "releases are made from main"
  git fetch --quiet --tags origin main
  [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main is not in step with GitHub. Push or pull first."
  if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
    [[ "$(git rev-parse "$TAG^{commit}")" == "$(git rev-parse HEAD)" ]] || fail "$TAG already marks a different commit"
  fi
  command -v gh >/dev/null || fail "GitHub's gh tool is missing. Install it with: brew install gh"
  gh auth status >/dev/null 2>&1 || fail "not signed in to GitHub. Run: gh auth login"
  DRAFT="$(gh release view "$TAG" --repo "$REPO" --json isDraft --jq .isDraft 2>/dev/null || echo none)"
  [[ "$DRAFT" != "false" ]] || fail "$TAG is already published"
  : "${SIGN_IDENTITY:?Set SIGN_IDENTITY. See Docs/DISTRIBUTION.md}" "${NOTARY_PROFILE:?Set NOTARY_PROFILE. See Docs/DISTRIBUTION.md}"
  export SIGN_IDENTITY NOTARY_PROFILE
  ./Scripts/release-preflight.sh --check-notary
else
  [[ -z "$(git status --porcelain)" ]] || echo "    note: uncommitted changes; a real release would stop here"
  export SIGN_IDENTITY="-"
fi

stage 2 "Vendor database and logos"
./Scripts/update-vendor-database.py --check
./Scripts/update-vendor-logos.py --check

stage 3 "Tests"
if ! swift test --build-path "$BUILD_PATH" > "$BUILD_PATH/release-tests.log" 2>&1; then
  grep -E "error:|failed" "$BUILD_PATH/release-tests.log" | head -20 >&2
  fail "tests failed. Full log: $BUILD_PATH/release-tests.log"
fi
echo "    $(grep -cE "^Test Case .* passed" "$BUILD_PATH/release-tests.log") tests passed"

stage 4 "Update from an older version, on a private feed"
(unset SIGN_IDENTITY BUILD_NUMBER DIST_DIR CHANNEL UNIVERSAL; ./Scripts/test-updates.sh)

# shellcheck source=/dev/null
source App/updates.env
export UPDATE_FEED_URL UPDATE_PUBLIC_KEY
if [[ "$DRY_RUN" == "1" ]]; then
  stage 5 "Build and package (ad-hoc signed)"
  ./Scripts/package-release.sh
else
  stage 5 "Build, sign, notarize, staple, and package"
  confirm "This uploads the app and disk image to Apple for notarization." "notarize"
  CONFIRM_APPLE_UPLOAD=yes ./Scripts/notarize-release.sh
fi

stage 6 "Archive contents"
./Scripts/validate-archive-contents.sh "$DIST_DIR"

stage 7 "Update feed"
./Scripts/make-update-feed.sh

if [[ "$DRY_RUN" == "1" ]]; then
  echo
  echo "Dry run finished. In $DIST_DIR:"
  (cd "$DIST_DIR" && ls -1 "OpenLANScanner-$VERSION-"* SHA256SUMS.txt appcast.xml)
  echo "Not done: Developer ID signing, notarization, Gatekeeper checks, and everything on GitHub."
  exit 0
fi

stage 8 "Draft release on GitHub"
ASSETS=("$DIST_DIR/OpenLANScanner-$VERSION-"*.dmg "$DIST_DIR/OpenLANScanner-$VERSION-"*.zip "$DIST_DIR/SHA256SUMS.txt" "$DIST_DIR/appcast.xml")
NOTES="$BUILD_PATH/release-notes.md"
{ cat "Docs/releases/$VERSION.md"; printf '\n### Checksums\n\n```\n'; cat "$DIST_DIR/SHA256SUMS.txt"; printf '```\n'; } > "$NOTES"
if [[ "$DRAFT" == "none" ]]; then
  gh release create "$TAG" --repo "$REPO" --draft --target "$(git rev-parse HEAD)" --title "Open LAN Scanner $VERSION" --notes-file "$NOTES"
else
  # A draft from the tag workflow holds unsigned builds. Replace all of them.
  gh release view "$TAG" --repo "$REPO" --json assets --jq '.assets[].name' | while read -r asset; do
    gh release delete-asset "$TAG" "$asset" --repo "$REPO" --yes
  done
  gh release edit "$TAG" --repo "$REPO" --title "Open LAN Scanner $VERSION" --notes-file "$NOTES"
fi
gh release upload "$TAG" "${ASSETS[@]}" --repo "$REPO"

stage 9 "Download the draft again and verify it"
CHECK="$(mktemp -d "${TMPDIR:-/tmp}/ols-release.XXXXXX")"
trap 'rm -rf -- "$CHECK"' EXIT
gh release download "$TAG" --repo "$REPO" --dir "$CHECK"
for asset in "${ASSETS[@]}"; do cmp "$asset" "$CHECK/$(basename "$asset")" || fail "$(basename "$asset") changed in transit"; done
DIST_DIR="$CHECK" ./Scripts/verify-release.sh

stage 10 "Publish"
confirm "This makes $VERSION public and offers it as an update." "publish $VERSION"
if [[ "$PRERELEASE" == "1" ]]; then
  gh release edit "$TAG" --repo "$REPO" --draft=false --prerelease
else
  gh release edit "$TAG" --repo "$REPO" --draft=false --prerelease=false --latest
fi
git fetch --quiet --tags origin
echo "    published. The Update feed workflow now checks the downloads and publishes the feed."
for _ in $(seq 60); do
  if curl -fsS --proto '=https' --max-time 20 "$UPDATE_FEED_URL" -o "$CHECK/live.xml" 2>/dev/null && cmp -s "$CHECK/live.xml" "$DIST_DIR/appcast.xml"; then
    ./Scripts/check-update-feed.py "$CHECK/live.xml" --version "$VERSION" --online
    echo "==> $VERSION is released: https://github.com/$REPO/releases/tag/$TAG"
    exit 0
  fi
  sleep 10
done
fail "the release is public, but the feed is not live yet. Check the Update feed workflow on GitHub."
