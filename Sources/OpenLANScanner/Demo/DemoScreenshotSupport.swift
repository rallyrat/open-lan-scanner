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
        yesterday[3].macAddress = "00:68:EB:00:00:99"
        for index in yesterday.indices where yesterday[index].hostname == "demo-tablet.example" {
            yesterday[index].status = .online
            yesterday[index].response = .responded
        }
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
            vendors: VendorDatabase(prefixes: Dictionary(rows.compactMap { row in
                guard let mac = row.macAddress, let vendor = row.vendor else { return nil }
                return (mac.replacingOccurrences(of: ":", with: "").prefix(6).description, vendor)
            }, uniquingKeysWith: { first, _ in first }))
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
            classificationStore: DeviceClassificationStore(fileURL: nil),
            // Reads the copy inside the app. Its folder is never written to in a demo.
            vendorDatabase: VendorDatabaseModel(store: VendorStore.bundledOnly()),
            defaults: defaults,
            isDemo: true
        )
        model.clearFilters()
        model.loadDemoResults(hosts())
        model.select(ip: "203.0.113.20")
        return model
    }

    /// A fictional household and office. Names and addresses are invented: the IP range is reserved
    /// for documentation, and only the first half of each MAC address, which names a manufacturer,
    /// is real.
    static func hosts(now: Date = Date()) -> [HostRecord] {
        [
            device(1, "demo-gateway", "00:15:6D:00:00:01", "Ubiquiti Inc", ms: 2, ping: true, ports: [80, 443],
                   favorite: "Demo Gateway", notes: "Fictional router for screenshots.", now: now),
            device(20, "demo-nas", "00:11:32:00:00:20", "Synology Incorporated", ms: 8, ports: [445, 22],
                   favorite: "Demo NAS", notes: "Fictional storage host for README screenshots.", now: now),
            device(42, "demo-laptop", "00:03:93:00:00:42", "Apple, Inc.", ms: 14, ports: [22, 5900], now: now),
            device(55, "demo-printer", "00:68:EB:00:00:55", "HP Inc.", ms: 21, ports: [80], now: now),
            device(12, "demo-raspberrypi", "28:CD:C1:00:00:12", "Raspberry Pi Trading Ltd", ms: 5, ports: [22], now: now),
            device(24, "demo-workstation", "00:06:5B:00:00:24", "Dell Inc.", ms: 3, ping: true, ports: [3389, 445], now: now),
            device(31, "kitchen-speaker", "00:0E:58:00:00:31", "Sonos, Inc.", ms: 11, now: now),
            device(33, "demo-tv", "00:00:F0:00:00:33", "Samsung Electronics Co.,Ltd", ms: 17, now: now),
            device(38, "garden-sensor", "00:4B:12:00:00:38", "Espressif Inc.", ms: 46, ports: [80], now: now),
            device(47, "demo-switch", "00:18:0A:00:00:47", "Cisco Meraki", ms: 2, ping: true, ports: [443], now: now),
            device(61, "demo-vm", "00:0C:29:00:00:61", "VMware, Inc.", ms: 1, ports: [22, 80], now: now),
            device(64, "demo-surface", "00:12:5A:00:00:64", "Microsoft Corporation", ms: 9, ports: [445], now: now),
            device(73, "demo-phone", "02:00:00:00:00:73", nil, ms: 62, ping: true, now: now),
            device(80, nil, "00:0A:EB:00:00:80", "TP-LINK TECHNOLOGIES CO.,LTD.", ms: 4, ping: true, now: now),
            silent(90, "demo-tablet", "00:05:02:00:00:90", "Apple, Inc.", .offline, hoursAgo: 25,
                   "It answered before, but not in the last 3 scans of this network. It is probably off, asleep, or disconnected.", now: now),
            silent(96, "demo-playstation", "00:04:1F:00:00:96", "Sony Interactive Entertainment Inc.", .offline, hoursAgo: 49,
                   "It answered before, but not in the last 5 scans of this network. It is probably off, asleep, or disconnected.", now: now),
            silent(200, "demo-thinkpad", "10:C5:95:00:00:C8", "Lenovo", .unknown, hoursAgo: 1,
                   "It did not answer this time. It may be asleep, busy, or disconnected. Scan again later to be surer.", now: now)
        ]
    }

    private static func address(_ last: Int) -> IPv4Address { IPv4Address(string: "203.0.113.\(last)")! }

    private static func device(
        _ last: Int, _ name: String?, _ mac: String, _ vendor: String?, ms: Double, ping: Bool = false,
        ports: [UInt16] = [], favorite: String? = nil, notes: String? = nil, now: Date
    ) -> HostRecord {
        let names = Dictionary(uniqueKeysWithValues: ServiceProbeDefinition.defaults.map { ($0.port, $0.name) })
        var evidence = ports.map { DiscoveryEvidence(kind: .tcpOpen, detail: "port \($0)", observedAt: now, latencyMs: ms) }
        if ping { evidence.insert(DiscoveryEvidence(kind: .icmpEcho, detail: "echo", observedAt: now, latencyMs: ms), at: 0) }
        if evidence.isEmpty { evidence = [DiscoveryEvidence(kind: .tcpRefused, detail: "port 445", observedAt: now, latencyMs: ms)] }
        let how = ping ? "answered a ping" : ports.isEmpty ? "refused a connection, which only a running device does" : "accepted a connection"
        return HostRecord(
            ip: address(last), status: .online, hostname: name.map { "\($0).example" }, macAddress: mac, vendor: vendor,
            responseTimeMs: ms, latencyKind: ping ? .icmp : .tcpProbe,
            services: ports.map { DiscoveredService(name: names[$0] ?? "tcp", port: $0) }, evidence: evidence,
            isFavorite: favorite != nil, customName: favorite, notes: notes, lastSeen: now, firstSeenInScan: now,
            statusExplanation: "It \(how) in the latest scan."
        )
    }

    private static func silent(
        _ last: Int, _ name: String, _ mac: String, _ vendor: String, _ status: HostReachability, hoursAgo: Double,
        _ explanation: String, now: Date
    ) -> HostRecord {
        let heard = now.addingTimeInterval(-hoursAgo * 3600)
        return HostRecord(
            ip: address(last), status: status, hostname: "\(name).example", macAddress: mac, vendor: vendor,
            lastSeen: heard, response: .noResponse, lastResponse: heard, statusExplanation: explanation
        )
    }
}

enum DemoScreenshotLaunchOptions {
    static var isDemoUI: Bool {
        CommandLine.arguments.contains("--demo-ui")
            || ProcessInfo.processInfo.environment["OLS_DEMO_UI"] == "1"
    }

    /// Lets a demo launch check its feed. Scripts/test-updates.sh uses it to stay away from real data.
    static var testsUpdates: Bool { CommandLine.arguments.contains("--demo-updates") }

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
