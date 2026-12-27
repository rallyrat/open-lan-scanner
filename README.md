# Open LAN Scanner

Native, open-source **macOS LAN scanner**. Scan local IPv4 ranges, review live hosts, and open common remote actions — without accounts, cloud backends, or Electron.

**Not affiliated with Advanced IP Scanner or Famatech.**

<p align="center">
  <img src="Resources/Assets.xcassets/AppIcon.appiconset/icon-256.png" alt="Open LAN Scanner icon" width="96" height="96">
</p>

![Main window with populated scan results and device inspector](Docs/assets/01-main-results.png)

<p align="center"><em>Main window: choose what to scan, filter the results, and act on a device. Demo data (RFC 5737 TEST-NET-3); no live network scan.</em></p>

| | |
|---|---|
| **Platform** | macOS 14.0+ on Apple silicon. Intel when you build from source |
| **Stack** | Swift, SwiftUI, AppKit table, Network.framework |
| **License** | MIT |
| **Status** | Early public release (`0.x`) |

## Features

- Interface picker with readable name, local IP, and subnet; CIDR, ranges, and single IPv4 targets
- Host discovery separate from service probes (TCP open/refuse, optional ICMP, best-effort Bonjour)
- Bounded concurrent scanning with cancel, progress, live results, and progressive enrichment
- Columns: status, IP (numeric sort), display name, MAC, vendor, probe latency, services — multi-select and copy
- Status for every device: Online, Offline, or Unknown, with the reason. One missed reply is never called offline
- Filters by status, response, vendor, device type, favorites, hostname, and MAC address. They combine with each other and with search
- Manufacturer names from the complete IEEE lists, with logos, looked up on your Mac
- Device type icons that you can change
- Automatic updates with signed downloads, if you allow them
- Column chooser with saved order, widths, and visibility
- Actions: SMB, HTTP/HTTPS, SSH, Screen Sharing (VNC), RDP (if a client is installed), Wake-on-LAN, Ping, Traceroute
- Favorites with notes; CSV/JSON export for all, filtered, or selected rows
- Compare saved scans on this Mac: shows time and range, flags uncertain matches, and reports a missing response only for addresses both scans checked
- Local preferences only — no telemetry or cloud backend

## Install (releases)

1. Download the `.dmg` (preferred) or `.zip` from the [latest GitHub Release](https://github.com/rallyrat/open-lan-scanner/releases).
2. Open the disk image and drag **Open LAN Scanner** into **Applications**.
3. If macOS blocks launch on an **unsigned / ad-hoc** build: try to open it once, then use **System Settings → Privacy & Security → Open Anyway** (on macOS 14, right-click the app → **Open**). Do not disable Gatekeeper globally.
4. Verify checksums when provided:

```bash
shasum -a 256 -c SHA256SUMS.txt
```

## First scan

1. Select a network interface (non-VPN preferred when listed).
2. Confirm the suggested range or enter CIDR / `a.b.c.d-e`. Problems are explained under the field.
3. Click **Scan** (⌘R). Stop at any time with **Stop** (⌘.).
4. Use the inspector, the **Device** menu, or a right-click for actions.

### Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘R / ⌘. | Scan / Stop |
| ⌘L | Edit range |
| ⌘F / ⇧⌘K | Find in results / Clear filters |
| ⌘O | Open the selected device |
| ⌘D | Add or edit a favorite |
| ⇧⌘C | Copy IP addresses |
| ⌥⌘I | Show or hide the inspector |
| ⌘Y | Compare saved scans |

### Permissions

| Permission | When |
|---|---|
| **Local Network** (macOS 15+) | First LAN probe / Bonjour use — allow in System Settings → Privacy & Security → Local Network if scans find nothing |
| Apple Events / Automation (optional) | Opening Terminal for Ping / SSH |

## Requirements

- **macOS 14.0+**
- Full **Xcode** app (not Command Line Tools alone) for local builds
- Architecture: build produces **arm64**, **x86_64**, or **universal** depending on the host; set `UNIVERSAL=1` for both. Release artifact names are derived from the binary via `lipo`

## Signing status

| Build | Meaning |
|---|---|
| Ad-hoc / unsigned | Default local and CI without secrets. Gatekeeper blocks the first launch; see [Install](#install-releases). |
| Developer ID signed | Requires `MACOS_CERTIFICATE_*` secrets. Still not Gatekeeper-trusted until notarized. |
| Notarized | Requires a Developer ID certificate and notarization credentials. The app and DMG are both stapled. Release notes never claim notarization when it was skipped. |

Ordinary `swift build` / `./Scripts/build-app.sh` never requires Apple credentials.

## Limitations

- **IPv4 only.** An IPv6 network is too large to scan address by address, so IPv6 ranges are refused with an explanation. A device that offers both is listed by its IPv4 address; one that offers only IPv6 is not listed.
- **Offline is a conclusion, not proof.** It needs at least two missed scans while others on the same network answered. A sleeping phone or a strict firewall can still look offline.
- Neighbor-cache MACs alone are not treated as proof a device is currently online.
- Interface binding uses supported Network.framework constraints; some routes cannot be forced — the UI explains this.
- Bonjour discovery is best-effort and often hostname-oriented; it is not a complete inventory.
- Response times are **TCP connect probe** latency unless an ICMP sample succeeds.
- Windows remote shutdown and Radmin are **not** supported ([notes](Docs/REMOTE_SHUTDOWN.md)).
- Early `0.x` software — expect rough edges.
- README screenshots use explicit demo data, not a live LAN capture.

## Build from source

```bash
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
export BUILD_PATH=/tmp/open-lan-scanner-build
git clone https://github.com/rallyrat/open-lan-scanner.git
cd open-lan-scanner
chmod +x Scripts/*.sh
swift test --build-path "$BUILD_PATH"
./Scripts/build-app.sh
open dist/OpenLANScanner.app
```

Package ZIP + DMG locally:

```bash
CREATE_DMG=1 ./Scripts/package-release.sh
```

## Documentation

- [Architecture](Docs/ARCHITECTURE.md)
- [Feature parity](Docs/FEATURE_PARITY.md)
- [Vendor database](Docs/VENDOR_DATABASE.md) and [manufacturer logos](Docs/VENDOR_LOGOS.md)
- [Automatic updates](Docs/UPDATES.md)
- [Distribution, sandbox, signing](Docs/DISTRIBUTION.md)
- [Maintainer guide](Docs/MAINTAINERS.md)
- [Contributing](CONTRIBUTING.md)
- [Security](SECURITY.md)
- [Changelog](CHANGELOG.md)
- [Design](DESIGN.md)
- [Third-party notices](THIRD_PARTY_NOTICES.md)

## Vendor data and logos

The complete public IEEE lists (54,471 prefixes) come with the app, and lookups happen on your Mac. **Settings → Vendor Database** updates them from IEEE, imports a CSV, or restores the bundled copy. A failed update leaves the current list in use. See [Vendor database](Docs/VENDOR_DATABASE.md).

Logos for 109 manufacturers identify who made a network adapter. They are trademarks of their owners and do not mean that a company endorses this app. Other manufacturers get a neutral icon. See [Manufacturer logos](Docs/VENDOR_LOGOS.md).

## Updates

Release builds ask once whether they may check for updates. A check reads one public file and sends nothing about you or your network. Updates must carry a valid signature and never interrupt a scan. Versions up to 0.1.2 cannot update themselves, so install 0.3.0 by hand. See [Automatic updates](Docs/UPDATES.md).

## Screenshots

All of them show the real app with `--demo-ui`: fictional devices on a reserved documentation network.

| | |
|---|---|
| ![Main window in dark mode](Docs/assets/04-main-dark.png) Dark mode | ![Offline devices only, with the reason in the inspector](Docs/assets/05-offline-filter.png) Offline devices, with the reason |
| ![Devices filtered by vendor](Docs/assets/06-vendor-filter.png) Filtered by vendor | ![Favorites in dark mode](Docs/assets/03-favorites-dark.png) Favorites |
| ![Inspector with actions and manufacturer](Docs/assets/02-inspector-actions.png) Inspector | ![Disk image window](Docs/assets/09-disk-image.png) Drag to install |
| ![Update settings](Docs/assets/07-settings-updates.png) Update settings | ![Vendor database settings](Docs/assets/08-settings-vendor-database.png) Vendor database settings |

Regenerate them, without any network probes:

```bash
./Scripts/export-demo-screenshots.sh
```

GitHub social preview: [`Docs/assets/github-social-preview.png`](Docs/assets/github-social-preview.png).

## CI

Workflows live in [`.github/workflows/`](.github/workflows/). `ci.yml` tests and packages every change. A `v*` tag builds a **draft** release. `update-feed.yml` publishes the signed update feed after a release is published. Releases themselves are made with `./Scripts/release.sh`; see the [maintainer guide](Docs/MAINTAINERS.md).

## License

MIT — see [LICENSE](LICENSE).
