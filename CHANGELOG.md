# Changelog

All notable changes to Open LAN Scanner are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.3.0] - 2026-12-28

### Added

- Device status: Online, Offline, Unknown, or Scanning, with a reason, the last response, and when the device was last seen
- Filters for status, response, vendor, device type, hostname, and MAC address. They combine, show counts, and can be restored at launch
- The complete IEEE MA-L, MA-M, and MA-S lists, which can be updated or restored in Settings
- Logos for 109 manufacturers, and neutral icons for the rest
- Device type icons, with a choice of type and icon for each device
- Automatic updates through Sparkle, with signed updates and an optional beta channel
- Vendor suggestions in search (macOS 15 or later)
- New CSV columns at the end of each row: response, status explanation, last seen, last response, manufacturer, and device type
- `Scripts/release.sh`, with a dry run, and an end-to-end update test

### Changed

- "Offline" now appears, but only after a known device misses at least two scans over ten minutes or more while others on the same network answer. One missed reply is Unknown
- Vendor is shown by default, and all columns fit at the default window size
- Settings are regrouped into General, Scanning, Appearance, Vendor Database, Updates, Privacy, and About
- Exports use the order shown in the table

### Removed

- `Scripts/download-oui.sh`, replaced by `Scripts/update-vendor-database.py` and the button in Settings

## [0.2.0] - not published

Its changes are part of 0.3.0.

### Added

- Results bar showing how many devices are visible and which filters are active, with Clear Filters (⇧⌘K)
- MAC search in colon, hyphen, Cisco dotted, and plain formats
- Column chooser (View > Columns or right-click the header) with Restore Default Columns
- Device menu, and shortcuts for scanning, filtering, copying, favorites, and the inspector
- "All Interfaces" scanning, and more Bonjour service types for device names
- Short help beside the range and results
- Release scripts for preflight checks, notarization, and verification
- Designed disk image with a drag-to-install layout
- Favorites import accepts plain addresses such as `"203.0.113.7"`

### Changed

- New app icon, with separate artwork for small sizes
- The menu bar and About window show "Open LAN Scanner" with its spaces, and About names the license
- Redesigned main window: scan controls on one row, result controls below, down to 800 × 480
- Inspector puts suggested actions first; favorites are edited in a sheet with Save and Cancel
- Settings are grouped into General, Data, and Advanced, and apply immediately
- Devices that did not answer are labeled "No response", never "offline"
- Comparing scans reports a missing response only for addresses both scans checked, and flags uncertain matches
- Stopped scans are no longer saved to history
- The accent color is teal throughout the app
- Column widths saved by earlier versions are reset once; column visibility is kept

### Removed

- Unused FTP and Telnet code. The app never offered these actions, although the documentation listed them
- Extra copies of the vendor sample inside the app

### Fixed

- Devices that advertise both IPv4 and IPv6 no longer lose their Bonjour name
- All browsed Bonjour service types are declared, so macOS no longer has a reason to block the newer ones
- IPv6 input, IPv6 searches, and IPv6-only networks are explained instead of being reported as invalid or disconnected
- Searching for ordinary words no longer matches unrelated MAC addresses
- An invalid range is explained beside the field from every way of starting a scan
- Clear Filters clears search, Responded Only, and Favorites Only
- The inspector no longer shows a device hidden by a filter
- Right-clicking a selected row keeps a multiple selection
- Cut, Paste, and Select All are back in the Edit menu
- A favorites or history file that cannot be read is copied aside instead of being overwritten
- Demo mode no longer reads or changes real settings, favorites, or history
- Developer ID builds include the Apple Events entitlement that SSH and Ping need

## [0.1.2] - 2026-11-02

### Fixed

- Launch crash when opening the app from a release DMG/ZIP: stop using SwiftPM `Bundle.module` for the OUI sample (its accessor could `fatalError` in packaged layouts) and package the CSV under `Contents/Resources`

## [0.1.1] - 2026-11-02

### Changed

- Native UI polish: layout tokens, interface → range → Scan toolbar, restructured inspector, Preferences tabs, History compare wording, and footer status layout
- Results table: practical default columns (Name, IP, Status, Services, Response), compact density preference, adaptive status colors, selection sync with the inspector, and clamped column-width persistence
- User-facing labels for discovery evidence (for example “TCP connection”, “Open TCP port”) instead of implementation identifiers
- Regenerated fictional demo screenshots (RFC 5737 TEST-NET-3)

### Security

- Harden Terminal/AppleScript device actions (argv quoting, username allow-list)
- Neutralize CSV spreadsheet formula injection on export (including leading whitespace/BOM); JSON export unchanged
- Bound OUI / favorites / history file sizes before load; timeout stalled reverse DNS; cap concurrent DNS lookups
- Cancel in-flight `NWConnection` probes on task cancellation
- Extract bounds-checked routing/ICMP parsers with deterministic fuzz tests; validate ICMP echo replies
- Hard-limit enrichment concurrency with metrics; pin GitHub Actions to commit SHAs
- Dedicated AddressSanitizer parser harness (`OLSParserSanitizerHarness`) with positive-control verification
- Strip AppleDouble/`._*` from release archives; archive content validation gate

### Fixed

- Packaging EXIT cleanup no longer fails CI after a successful ZIP/DMG build
- Swift 5.10 MainActor / Task capture CI failures

### Added

- Local cleanup tooling (`Scripts/clean-local.sh`) and maintainer follow-ups documentation
- Demo-mode README screenshots captured without live network probes

## [0.1.0] - 2026-11-02

Initial public early release.

### Added

- Native macOS app (Swift / SwiftUI + AppKit results table) for local IPv4 LAN scanning
- Interface selection with suggested subnet, CIDR / range / single-IP targets
- Bounded concurrent TCP discovery with live results, cancel, and progress
- Hostname (reverse DNS), neighbor MAC when available, bundled OUI vendor sample
- Configurable service probes (SSH, HTTP, HTTPS, SMB, RDP, VNC, and optional ports)
- Favorites with custom names and notes; CSV / JSON export; favorites import/export
- Device actions: SMB, HTTP(S), SSH, VNC, RDP (when a client is installed), Wake-on-LAN, Ping, Traceroute
- Preferences for concurrency, timeouts, retries, and probe set
- App icon, packaging scripts (ZIP + DMG), unit tests for parsing / scan engine / export
- CI workflow and tag-based release workflow (unsigned artifacts unless secrets are configured)

### Known limitations

- Early release (`0.x`); treat results as best-effort discovery, not an inventory authority
- MAC addresses generally only for directly connected L2 neighbors
- Latency shown is TCP probe time by default
- Windows remote shutdown and Radmin are not supported
- Ad-hoc signed builds are not notarized unless you configure Developer ID secrets

[Unreleased]: https://github.com/rallyrat/open-lan-scanner/compare/v0.3.0...HEAD
[0.3.0]: https://github.com/rallyrat/open-lan-scanner/releases/tag/v0.3.0
[0.1.2]: https://github.com/rallyrat/open-lan-scanner/releases/tag/v0.1.2
[0.1.1]: https://github.com/rallyrat/open-lan-scanner/releases/tag/v0.1.1
[0.1.0]: https://github.com/rallyrat/open-lan-scanner/releases/tag/v0.1.0
