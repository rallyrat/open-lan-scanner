import Foundation

/// Whether a device is on the network, as far as the evidence shows. This is a judgement; what the
/// device did in one scan is `ScanResponse`. See `DeviceStatusClassifier` for the rules.
public enum HostReachability: String, Sendable, Codable, CaseIterable {
    /// Not enough evidence either way.
    case unknown
    /// Answered in the latest scan.
    case online
    /// Known to this Mac, and silent in several scans under conditions where it used to answer.
    case offline
    /// The running scan has not decided yet.
    case scanning

    public var displayLabel: String {
        switch self {
        case .online: return "Online"
        case .offline: return "Offline"
        case .unknown: return "Unknown"
        case .scanning: return "Scanning"
        }
    }
}

/// What happened when a scan checked an address. Kept apart from the device's status, because
/// silence alone never shows that a device is off.
public enum ScanResponse: String, Sendable, Codable {
    case responded
    case noResponse
    /// The scan ended, was stopped, or was blocked before it could check this address.
    case notChecked
    case pending

    public var displayLabel: String {
        switch self {
        case .responded: return "Responded"
        case .noResponse: return "No response"
        case .notChecked: return "Not checked"
        case .pending: return "Waiting"
        }
    }
}

public struct DiscoveredService: Hashable, Sendable, Codable, Identifiable {
    public var id: String { "\(name):\(port)" }
    public var name: String
    public var port: UInt16
    public var transport: String

    public init(name: String, port: UInt16, transport: String = "tcp") {
        self.name = name
        self.port = port
        self.transport = transport
    }
}

public struct HostRecord: Identifiable, Hashable, Sendable, Codable {
    public var id: String { ip.dotted }
    public var ip: IPv4Address
    public var status: HostReachability
    public var hostname: String?
    public var macAddress: String?
    public var vendor: String?
    public var responseTimeMs: Double?
    public var latencyKind: LatencyKind
    public var services: [DiscoveredService]
    public var evidence: [DiscoveryEvidence]
    public var isFavorite: Bool
    public var customName: String?
    public var notes: String?
    /// Last sign of the device: a response, or an entry in this Mac's neighbor table.
    public var lastSeen: Date?
    public var firstSeenInScan: Date?
    public var response: ScanResponse
    /// Last time the device itself answered, in this scan or a saved one.
    public var lastResponse: Date?
    /// Why the status is what it is, in a sentence for the user.
    public var statusExplanation: String?
    /// Device type the user chose, if any.
    public var classification: DeviceClassification?

    public enum LatencyKind: String, Sendable, Codable {
        case none
        case tcpProbe
        case icmp

        /// User-facing label (never expose raw enum cases in UI).
        public var displayLabel: String {
            switch self {
            case .none: return "—"
            case .tcpProbe: return "TCP connection"
            case .icmp: return "ICMP echo"
            }
        }
    }

    public var responseSummary: String {
        guard let ms = responseTimeMs else { return "—" }
        switch latencyKind {
        case .none:
            return String(format: "%.0f ms", ms)
        case .tcpProbe, .icmp:
            return String(format: "%.0f ms · %@", ms, latencyKind.displayLabel)
        }
    }

    public init(
        ip: IPv4Address,
        status: HostReachability = .unknown,
        hostname: String? = nil,
        macAddress: String? = nil,
        vendor: String? = nil,
        responseTimeMs: Double? = nil,
        latencyKind: LatencyKind = .none,
        services: [DiscoveredService] = [],
        evidence: [DiscoveryEvidence] = [],
        isFavorite: Bool = false,
        customName: String? = nil,
        notes: String? = nil,
        lastSeen: Date? = nil,
        firstSeenInScan: Date? = nil,
        response: ScanResponse? = nil,
        lastResponse: Date? = nil,
        statusExplanation: String? = nil
    ) {
        self.ip = ip
        self.status = status
        self.hostname = hostname
        self.macAddress = macAddress
        self.vendor = vendor
        self.responseTimeMs = responseTimeMs
        self.latencyKind = latencyKind
        self.services = services
        self.evidence = evidence
        self.isFavorite = isFavorite
        self.customName = customName
        self.notes = notes
        self.lastSeen = lastSeen
        self.firstSeenInScan = firstSeenInScan
        // Only an answer in the current scan makes a device online.
        self.response = response ?? (status == .online ? .responded : .noResponse)
        self.lastResponse = lastResponse ?? (status == .online ? lastSeen : nil)
        self.statusExplanation = statusExplanation
    }

    /// Manufacturer as shown to people. `vendor` keeps the official registered name.
    public var vendorLabel: String? { VendorName.label(vendor: vendor, macAddress: macAddress) }

    public var brand: VendorBrand? { VendorBrands.shared.brand(for: vendor) }

    /// Results older than this describe the past, not the present.
    public static let currentInterval: TimeInterval = 15 * 60

    public var displayName: String {
        if let customName, !customName.isEmpty { return customName }
        if let hostname, let friendly = HostNaming.cleaned(hostname) {
            return HostNaming.friendlyDisplayName(friendly)
        }
        return ip.dotted
    }

    public mutating func merge(_ other: HostRecord) {
        precondition(ip == other.ip)
        // An answer settles both questions and cannot be undone by a later, weaker observation.
        if other.response == .responded {
            response = .responded
            status = .online
            statusExplanation = other.statusExplanation
        } else if response != .responded {
            response = other.response
            status = other.status
            statusExplanation = other.statusExplanation
        }
        lastResponse = [lastResponse, other.lastResponse].compactMap { $0 }.max()
        // Keep an existing network name; fill only when we still lack one.
        if HostNaming.cleaned(hostname) == nil, let incoming = HostNaming.cleaned(other.hostname) {
            hostname = incoming
        }
        if let mac = other.macAddress, !mac.isEmpty { macAddress = mac }
        if let vendor = other.vendor, !vendor.isEmpty { self.vendor = vendor }
        if let ms = other.responseTimeMs {
            if responseTimeMs == nil || ms < (responseTimeMs ?? .greatestFiniteMagnitude) {
                responseTimeMs = ms
                latencyKind = other.latencyKind
            }
        }
        var byPort = Dictionary(uniqueKeysWithValues: services.map { ($0.port, $0) })
        for service in other.services {
            byPort[service.port] = service
        }
        services = byPort.values.sorted { $0.port < $1.port }

        var evidenceKeys = Set(evidence.map { "\($0.kind.rawValue)|\($0.detail)" })
        for item in other.evidence where evidenceKeys.insert("\(item.kind.rawValue)|\(item.detail)").inserted {
            evidence.append(item)
        }

        if other.isFavorite { isFavorite = true }
        if let customName = other.customName { self.customName = customName }
        if let notes = other.notes { self.notes = notes }
        if let lastSeen = other.lastSeen {
            if self.lastSeen == nil || lastSeen > self.lastSeen! {
                self.lastSeen = lastSeen
            }
        }
        if firstSeenInScan == nil {
            firstSeenInScan = other.firstSeenInScan ?? other.lastSeen
        }
    }
}
