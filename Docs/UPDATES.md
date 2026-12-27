# Automatic updates

Open LAN Scanner updates itself with [Sparkle 2](https://sparkle-project.org/). This page is for maintainers.

## How it works

| Piece | Where |
|---|---|
| App code | `Sources/OpenLANScanner/UpdateController.swift` |
| Feed address and public key | `App/updates.env`, written into release builds by `Scripts/build-app.sh` |
| Feed | `https://rallyrat.github.io/open-lan-scanner/appcast.xml`, on GitHub Pages |
| Downloads | The ZIP attached to each GitHub release |
| Private key | The maintainer's login Keychain, account `open-lan-scanner`. Nowhere else |

Ordinary builds have no feed and never check. `SUPromptUserOnFirstLaunch` makes a release build ask before its first check.

1. `Scripts/make-update-feed.sh` adds the new version to the live feed and signs it on the maintainer's Mac.
2. `Scripts/release.sh` attaches the feed to the draft release, downloads everything again, verifies it, and publishes.
3. Publishing starts the **Update feed** workflow. It checks that every entry points at a download of the right size, then puts the feed on GitHub Pages. It holds no key, so it cannot change the feed.

A draft is never advertised, because the workflow runs only for published releases.

## What protects users

- Both the feed and the archive need a valid EdDSA signature. The archive is checked before it is unpacked.
- Release builds are also signed with Developer ID and notarized.
- Everything uses HTTPS. `verify-release.sh` rejects a build with any other feed or an exception from HTTPS.
- Only a higher build number is offered, so nobody is moved to an older version. Raise `BUILD_NUMBER` for every release, including betas.
- Updates and relaunches wait until a scan ends.
- A check sends no profile, device identifier, or scan data.

## Channels

`./Scripts/release.sh X.Y.Z --prerelease` publishes a GitHub pre-release and marks its entry `beta`. Only people who turned on **Include beta versions** are offered it.

## Set up once

1. On GitHub, open **Settings → Pages** and set **Source** to **GitHub Actions**.
2. Under **Settings → Environments → github-pages**, allow tags matching `v*` to deploy.
3. On the release Mac, check that the key is present and matches `App/updates.env`:

   ```bash
   /tmp/open-lan-scanner-build/artifacts/sparkle/Sparkle/bin/generate_keys --account open-lan-scanner -p
   ```

## Back up the key

**If the key and every backup are lost, installed copies cannot be updated with it.** Export it once, and keep the file in a password manager or on an encrypted drive:

```bash
/tmp/open-lan-scanner-build/artifacts/sparkle/Sparkle/bin/generate_keys --account open-lan-scanner -x ~/Desktop/ols-update-key
```

Then delete the exported file. Never commit it, paste it into an issue or chat, or store it on GitHub. To restore it on another Mac, run the same tool with `-f <file>`.

To replace a key, publish a release that contains the new public key but is signed with the old one. Never change the update key and the Developer ID certificate in the same release: Sparkle needs one of them to stay the same.

## Test

```bash
./Scripts/test-updates.sh
```

This takes about a minute and a half. It builds two versions with a throwaway key, serves a private feed on this Mac, and lets the older app update itself. It also checks that the app refuses an altered archive, an archive signed with another key, an altered, unsigned, or wrongly signed feed, an older version, and an unrequested beta, and that it keeps running offline. `--keep DIR` leaves the builds for a manual test.

It uses ad-hoc signatures, so it does not cover Developer ID or notarization. After the first two public releases, update a real installed copy by hand.

## If something goes wrong

| Problem | Do this |
|---|---|
| The workflow failed after publishing | Fix the cause, then run **Update feed** by hand with the tag |
| A bad version is public | Publish a fixed version with a higher build number. A lower one is never offered |
| "The Keychain key does not match" | Restore the key from its backup. Do not create a new one |
