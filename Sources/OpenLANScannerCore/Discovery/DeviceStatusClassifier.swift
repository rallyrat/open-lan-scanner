import Foundation

/// Decides Online, Offline, or Unknown for devices this Mac already knows, from the scan that just
/// ended and the saved ones.
///
/// Offline needs all of these. Anything less is Unknown:
/// - the device answered an earlier saved scan of this same network;
/// - at least two finished scans in a row since then checked its address and heard nothing, and the
///   first of them was at least ten minutes ago;
/// - those scans used the same discovery settings as the one it answered;
/// - this Mac's neighbor table does not list it, and other devices did answer.
///
/// "Same network" cannot be read from the address: many networks use 192.168.1.0/24. Two scans are
/// taken to be of one network when some device answered both at the same IP and MAC address.
public struct DeviceStatusClassifier: Sendable {
    public static let requiredMisses = 2
    public static let requiredSpan: TimeInterval = 10 * 60
    /// Devices not heard from for longer than this are no longer listed.
    public static let memory: TimeInterval = 30 * 24 * 3600
    /// Bounds the work: reading a saved range expands every address in it.
    static let maximumScans = 40

    public struct CurrentScan: Sendable {
        public var finishedAt: Date
        public var addresses: Set<UInt32>
        public var preferencesSummary: String
        /// False when the scan was stopped or macOS blocked it.
        public var isConclusive: Bool

        public init(finishedAt: Date, addresses: Set<UInt32>, preferencesSummary: String, isConclusive: Bool) {
            self.finishedAt = finishedAt
            self.addresses = addresses
            self.preferencesSummary = preferencesSummary
            self.isConclusive = isConclusive
        }
    }

    private struct PastScan {
        var date: Date
        var summary: String
        var addresses: Set<UInt32>
        var responders: [UInt32: ScanHostSnapshot]
    }

    private let scan: CurrentScan
    private let responders: [HostRecord]
    /// Newest first, this network only.
    private let past: [PastScan]

    public init(scan: CurrentScan, hosts: [HostRecord], history: [ScanSnapshot]) {
        self.scan = scan
        responders = hosts.filter { $0.response == .responded }
        let current = Set(responders.compactMap { Self.identity($0.ip, $0.macAddress) })
        let cutoff = scan.finishedAt.addingTimeInterval(-Self.memory)
        past = current.isEmpty ? [] : history
            .filter { $0.createdAt > cutoff && $0.createdAt <= scan.finishedAt }
            .sorted { $0.createdAt > $1.createdAt }
            .lazy
            .filter { snapshot in
                snapshot.hosts.contains { host in
                    host.responded && Self.identity(host.ip, host.macAddress).map(current.contains) ?? false
                }
            }
            .prefix(Self.maximumScans)
            .compactMap { snapshot in
                guard let range = try? AddressRangeParser.parse(snapshot.targetExpression) else { return nil }
                return PastScan(
                    date: snapshot.createdAt, summary: snapshot.preferencesSummary,
                    addresses: Set(range.addresses.map(\.rawValue)),
                    responders: Dictionary(
                        snapshot.hosts.filter(\.responded).map { ($0.ip.rawValue, $0) }, uniquingKeysWith: { first, _ in first }
                    )
                )
            }
    }

    /// Fills in status, explanation, and last-response times, and adds devices that answered earlier
    /// scans of this network but not this one.
    public func classify(_ hosts: [HostRecord]) -> [HostRecord] {
        var result = hosts.map(assess)
        guard scan.isConclusive else { return result }

        let listed = Set(hosts.map(\.ip.rawValue))
        let answeredMACs = Set(responders.compactMap { Self.normalized($0.macAddress) })
        var considered = Set<UInt32>()
        for snapshot in past {
            for (ip, device) in snapshot.responders where considered.insert(ip).inserted {
                guard !listed.contains(ip), scan.addresses.contains(ip) else { continue }
                // The same hardware answered at another address, so it moved.
                if let mac = Self.normalized(device.macAddress), answeredMACs.contains(mac) { continue }
                result.append(assess(HostRecord(
                    ip: device.ip, status: .unknown, hostname: device.hostname, macAddress: device.macAddress
                )))
            }
        }
        return result
    }

    private func assess(_ host: HostRecord) -> HostRecord {
        var host = host
        let known = past.first { $0.responders[host.ip.rawValue] != nil }
        let earlier = known?.responders[host.ip.rawValue]
        if host.response != .responded, let known {
            let heard = earlier?.lastResponse ?? known.date
            host.lastResponse = [host.lastResponse, heard].compactMap { $0 }.max()
            host.lastSeen = [host.lastSeen, heard].compactMap { $0 }.max()
        }
        (host.response, host.status, host.statusExplanation) = verdict(for: host, known: known, device: earlier)
        return host
    }

    private func verdict(
        for host: HostRecord, known: PastScan?, device: ScanHostSnapshot?
    ) -> (ScanResponse, HostReachability, String) {
        if host.response == .responded {
            let kinds = Set(host.evidence.map(\.kind))
            let how = kinds.contains(.icmpEcho) ? "answered a ping"
                : kinds.contains(.tcpOpen) ? "accepted a connection"
                : kinds.contains(.tcpRefused) ? "refused a connection, which only a running device does"
                : kinds.contains(.bonjour) ? "announced itself with Bonjour" : "answered"
            return (.responded, .online, "It \(how) in the latest scan.")
        }
        let ip = host.ip.rawValue
        guard scan.addresses.contains(ip) else {
            return (.notChecked, .unknown, "The latest scan did not include this address.")
        }
        guard scan.isConclusive else {
            return (.notChecked, .unknown, "The latest scan did not finish, so this device may not have been checked.")
        }
        func unknown(_ reason: String) -> (ScanResponse, HostReachability, String) { (.noResponse, .unknown, reason) }

        if host.evidence.contains(where: { $0.kind == .neighborEntry }) {
            return unknown("It did not answer, but this Mac’s network still lists it. It may be on behind a firewall, or have just left.")
        }
        guard !responders.isEmpty else {
            return unknown("No device answered this scan, so the problem may be this Mac’s connection.")
        }
        guard let known else {
            return unknown("It did not answer, and no recent saved scan of this network shows it answering.")
        }
        let misses = past.prefix { $0.date > known.date }.filter { $0.addresses.contains(ip) }
        guard ([scan.preferencesSummary] + misses.map(\.summary)).allSatisfy({ $0 == known.summary }) else {
            return unknown("It did not answer, but discovery settings have changed since it last did.")
        }
        let first = misses.last?.date ?? scan.finishedAt
        let count = misses.count + 1
        guard count >= Self.requiredMisses, scan.finishedAt.timeIntervalSince(first) >= Self.requiredSpan else {
            return unknown("It did not answer this time. It may be asleep, busy, or disconnected. Scan again later to be surer.")
        }
        return (.noResponse, .offline,
                "It answered before, but not in the last \(count) scans of this network. It is probably off, asleep, or disconnected.")
    }

    private static func normalized(_ mac: String?) -> String? { mac.flatMap(MACAddressParsing.parse)?.normalized }

    private static func identity(_ ip: IPv4Address, _ mac: String?) -> String? {
        normalized(mac).map { "\(ip.dotted) \($0)" }
    }
}
