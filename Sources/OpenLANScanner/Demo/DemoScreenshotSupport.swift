import AppKit
import Foundation
import OpenLANScannerCore

/// Deterministic fictional LAN used only when screenshot/demo mode is explicitly activated.
/// Never used by normal launches. Addresses and MACs are documentation placeholders.
enum DemoScreenshotCatalog {
    static let adapter = NetworkInterfaceInfo(
        name: "en0",
        displayName: "Demo Wi‑Fi",
        ipv4: IPv4Address(string: "203.0.113.10")!,
        prefixLength: 24,
        isUp: true,
        isLoopback: false,
        isLikelyVPN: false
    )

    struct Interfaces: InterfaceEnumerating {
        func usableIPv4Interfaces() -> [NetworkInterfaceInfo] { [adapter] }
    }

    /// Edge cases for layout checks: long names, many services, and a high response time.
    static func longNameHosts(now: Date = Date()) -> [HostRecord] {
        var rows = hosts(now: now)
        rows[2].hostname = "third-floor-conference-room-presentation-laptop-with-a-very-long-name.demo.example"
        rows[2].services = ServiceProbeDefinition.defaults.map { DiscoveredService(name: $0.name, port: $0.port) }
        rows[2].responseTimeMs = 12_345
        rows[1].customName = "Archive storage for the design and photography teams, second rack"
        rows[1].notes = String(repeating: "A long fictional note that should wrap instead of clipping. ", count: 4)
        return rows
    }

    static func favorites() -> [FavoriteDevice] {
        hosts().filter { $0.isFavorite }.map {
            FavoriteDevice(ip: $0.ip, macAddress: $0.macAddress, customName: $0.customName ?? "", notes: $0.notes ?? "")
        }
    }

    static func history(now: Date = Date()) -> [ScanSnapshot] {
        func snapshot(_ hours: Double, _ target: String, _ rows: [HostRecord]) -> ScanSnapshot {
            ScanSnapshot(
                createdAt: now.addingTimeInterval(-hours * 3600),
                targetExpression: target,
                interfaceNote: adapter.menuLabel,
                onlineCount: rows.filter { $0.status == .online }.count,
                probedCount: (try? AddressRangeParser.parse(target).count) ?? 0,
                preferencesSummary: "demo",
                hosts: rows.map(ScanHostSnapshot.init(from:))
            )
        }
        let current = hosts(now: now)
        var yesterday = current
        yesterday[1].customName = "Old NAS"
        yesterday[1].services.removeLast()
        yesterday[2].ip = IPv4Address(string: "203.0.113.77")!
        yesterday[3].macAddress = "02:00:00:11:22:99"
        yesterday.append(
            HostRecord(ip: IPv4Address(string: "203.0.113.90")!, status: .online, hostname: "demo-tablet.example")
        )
        yesterday.removeFirst()
        return [
            snapshot(1, "203.0.113.0/24", current),
            snapshot(25, "203.0.113.0/24", yesterday),
            snapshot(49, "203.0.113.1-60", Array(current.prefix(3)))
        ]
    }

    /// Simulated transports. Scanning in demo mode exercises the real engine without any network I/O.
    static func engine() -> ScanEngine {
        let rows = hosts().filter { $0.status == .online }
        let tcp = SimulatedTCPProbe(
            openPorts: Dictionary(uniqueKeysWithValues: rows.map { ($0.ip, Set($0.services.map(\.port))) }),
            latencyMs: 8
        )
        tcp.stallMs = 90
        return ScanEngine(dependencies: ScanEngineDependencies(
            tcp: tcp,
            neighbors: StaticNeighborTable(mapping: Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                row.macAddress.map { (row.ip, $0) }
            })),
            hostnames: StaticHostnameResolver(mapping: Dictionary(uniqueKeysWithValues: rows.compactMap { row in
                row.hostname.map { (row.ip, $0) }
            })),
            vendors: OUIVendorLookup(prefixes: ["020000": "Locally administered (demo)"])
        ))
    }

    /// Fully isolated model: fictional adapter, simulated probes, in-memory favorites and
    /// history, and a throwaway preferences domain. The person's own data is never opened.
    @MainActor
    static func makeModel() -> ScanSessionViewModel {
        let suite = "org.openlanscanner.demo"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let historyStore = InMemoryScanHistoryStore(retentionLimit: ScanSessionViewModel.maxHistoryRetention)
        try? historyStore.save(history())
        let model = ScanSessionViewModel(
            engine: engine(),
            interfaceEnumerator: Interfaces(),
            favoritesStore: InMemoryFavoritesStore(items: favorites()),
            historyStore: historyStore,
            defaults: defaults,
            isDemo: true
        )
        model.clearFilters()
        model.loadDemoResults(hosts())
        model.select(ip: "203.0.113.20")
        return model
    }

    static func hosts(now: Date = Date()) -> [HostRecord] {
        [
            HostRecord(
                ip: IPv4Address(string: "203.0.113.1")!,
                status: .online,
                hostname: "demo-gateway.example",
                macAddress: "02:00:00:11:22:01",
                vendor: "Locally administered (demo)",
                responseTimeMs: 2,
                latencyKind: .icmp,
                services: [
                    DiscoveredService(name: "http", port: 80),
                    DiscoveredService(name: "https", port: 443)
                ],
                evidence: [
                    DiscoveryEvidence(kind: .icmpEcho, detail: "echo reply", observedAt: now, latencyMs: 2),
                    DiscoveryEvidence(kind: .tcpOpen, detail: "tcp/80", observedAt: now, latencyMs: 4)
                ],
                isFavorite: true,
                customName: "Demo Gateway",
                notes: "Documentation placeholder — not a real device.",
                lastSeen: now,
                firstSeenInScan: now
            ),
            HostRecord(
                ip: IPv4Address(string: "203.0.113.20")!,
                status: .online,
                hostname: "demo-nas.example",
                macAddress: "02:00:00:11:22:20",
                vendor: "Locally administered (demo)",
                responseTimeMs: 8,
                latencyKind: .tcpProbe,
                services: [
                    DiscoveredService(name: "smb", port: 445),
                    DiscoveredService(name: "ssh", port: 22)
                ],
                evidence: [
                    DiscoveryEvidence(kind: .tcpOpen, detail: "tcp/445", observedAt: now, latencyMs: 8),
                    DiscoveryEvidence(kind: .tcpOpen, detail: "tcp/22", observedAt: now, latencyMs: 9)
                ],
                isFavorite: true,
                customName: "Demo NAS",
                notes: "Fictional storage host for README screenshots.",
                lastSeen: now,
                firstSeenInScan: now
            ),
            HostRecord(
                ip: IPv4Address(string: "203.0.113.42")!,
                status: .online,
                hostname: "demo-laptop.example",
                macAddress: "02:00:00:11:22:42",
                vendor: "Locally administered (demo)",
                responseTimeMs: 14,
                latencyKind: .tcpProbe,
                services: [
                    DiscoveredService(name: "ssh", port: 22),
                    DiscoveredService(name: "vnc", port: 5900)
                ],
                evidence: [
                    DiscoveryEvidence(kind: .tcpOpen, detail: "tcp/22", observedAt: now, latencyMs: 14)
                ],
                isFavorite: false,
                customName: nil,
                notes: nil,
                lastSeen: now,
                firstSeenInScan: now
            ),
            HostRecord(
                ip: IPv4Address(string: "203.0.113.55")!,
                status: .online,
                hostname: "demo-printer.example",
                macAddress: "02:00:00:11:22:55",
                vendor: "Locally administered (demo)",
                responseTimeMs: 21,
                latencyKind: .tcpProbe,
                services: [
                    DiscoveredService(name: "http", port: 80)
                ],
                evidence: [
                    DiscoveryEvidence(kind: .tcpRefused, detail: "tcp/445 refused", observedAt: now),
                    DiscoveryEvidence(kind: .tcpOpen, detail: "tcp/80", observedAt: now, latencyMs: 21)
                ],
                isFavorite: false,
                lastSeen: now,
                firstSeenInScan: now
            ),
            HostRecord(
                ip: IPv4Address(string: "203.0.113.200")!,
                status: .unknown,
                hostname: nil,
                macAddress: nil,
                vendor: nil,
                responseTimeMs: nil,
                latencyKind: .none,
                services: [],
                evidence: [],
                isFavorite: false,
                lastSeen: nil,
                firstSeenInScan: now
            )
        ]
    }
}

enum DemoScreenshotLaunchOptions {
    static var isDemoUI: Bool {
        CommandLine.arguments.contains("--demo-ui")
            || ProcessInfo.processInfo.environment["OLS_DEMO_UI"] == "1"
    }

    /// Directory for in-process window captures. Empty means run interactive demo UI only.
    static var exportDirectory: URL? {
        guard let index = CommandLine.arguments.firstIndex(of: "--export-screenshots") else {
            if let env = ProcessInfo.processInfo.environment["OLS_EXPORT_SCREENSHOTS"], !env.isEmpty {
                return URL(fileURLWithPath: env, isDirectory: true)
            }
            return nil
        }
        let next = CommandLine.arguments.index(after: index)
        guard next < CommandLine.arguments.count else { return nil }
        return URL(fileURLWithPath: CommandLine.arguments[next], isDirectory: true)
    }
}

/// Captures the app's own window in-process, so no Screen Recording permission is needed.
@MainActor
enum DemoWindowCapture {
    static func capture(_ window: NSWindow, to url: URL) throws {
        // The frame view includes the title bar and toolbar, which people see too.
        guard let content = window.contentView else { throw CaptureError.noWindow }
        let view = content.superview ?? content
        view.layoutSubtreeIfNeeded()
        guard view.bounds.width > 1, view.bounds.height > 1,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)
        else { throw CaptureError.bitmapFailed }
        view.cacheDisplay(in: view.bounds, to: rep)
        guard let data = rep.representation(using: .png, properties: [:]) else {
            throw CaptureError.encodeFailed
        }
        try data.write(to: url, options: .atomic)
    }

    enum CaptureError: Error, LocalizedError {
        case noWindow
        case bitmapFailed
        case encodeFailed

        var errorDescription: String? {
            switch self {
            case .noWindow: return "No visible app window to capture."
            case .bitmapFailed: return "Could not allocate a bitmap for the window."
            case .encodeFailed: return "PNG encoding failed."
            }
        }
    }
}
