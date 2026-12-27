import Foundation
import os

public struct ScanHostSnapshot: Hashable, Sendable, Codable, Identifiable {
    public var id: String { ip.dotted }
    public var ip: IPv4Address
    public var status: HostReachability
    public var hostname: String?
    public var customName: String?
    public var macAddress: String?
    public var services: [DiscoveredService]
    public var evidenceKinds: [String]
    /// Saved from 0.3.0. Earlier scans recorded `status == .online` for every device that answered.
    public var response: ScanResponse?
    public var lastResponse: Date?

    public var responded: Bool { response.map { $0 == .responded } ?? (status == .online) }

    public init(from host: HostRecord) {
        self.ip = host.ip
        self.status = host.status
        self.hostname = host.hostname
        self.customName = host.customName
        self.macAddress = host.macAddress
        self.services = host.services
        self.evidenceKinds = host.evidence.map(\.kind.rawValue)
        self.response = host.response
        self.lastResponse = host.lastResponse
    }

    public init(
        ip: IPv4Address,
        status: HostReachability,
        hostname: String? = nil,
        customName: String? = nil,
        macAddress: String? = nil,
        services: [DiscoveredService] = [],
        evidenceKinds: [String] = []
    ) {
        self.ip = ip
        self.status = status
        self.hostname = hostname
        self.customName = customName
        self.macAddress = macAddress
        self.services = services
        self.evidenceKinds = evidenceKinds
    }
}

public struct ScanSnapshot: Identifiable, Hashable, Sendable, Codable {
    public var id: UUID
    public var createdAt: Date
    public var targetExpression: String
    public var interfaceNote: String?
    public var onlineCount: Int
    public var probedCount: Int
    public var preferencesSummary: String
    public var hosts: [ScanHostSnapshot]

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        targetExpression: String,
        interfaceNote: String?,
        onlineCount: Int,
        probedCount: Int,
        preferencesSummary: String,
        hosts: [ScanHostSnapshot]
    ) {
        self.id = id
        self.createdAt = createdAt
        self.targetExpression = targetExpression
        self.interfaceNote = interfaceNote
        self.onlineCount = onlineCount
        self.probedCount = probedCount
        self.preferencesSummary = preferencesSummary
        self.hosts = hosts
    }
}

public struct ServiceChange: Hashable, Sendable, Codable {
    public var ip: IPv4Address
    public var before: [DiscoveredService]
    public var after: [DiscoveredService]
}

/// The device kept its address but its name differs between the two scans.
public struct LabelChange: Hashable, Sendable {
    public var ip: IPv4Address
    public var before: String
    public var after: String
}

/// The same hardware address answered at a different IP. Likely one device, never certain.
public struct AddressChange: Hashable, Sendable {
    public var macAddress: String
    public var before: ScanHostSnapshot
    public var after: ScanHostSnapshot
}

/// One IP answered in both scans with different hardware addresses, so it may be two devices.
public struct IdentityConflict: Hashable, Sendable {
    public var before: ScanHostSnapshot
    public var after: ScanHostSnapshot
}

/// How the address ranges of two scans relate.
public enum ScopeRelation: Sendable, Equatable {
    case identical
    case overlapping(sharedAddresses: Int)
    case disjoint
    /// A saved range could not be read back.
    case unknown
}

public struct ScanComparison: Sendable, Equatable {
    public var scope: ScopeRelation
    public var newlyObserved: [ScanHostSnapshot]
    /// Seen online before; no live evidence in the newer snapshot. Not proof they left the network.
    public var previouslyObservedNoResponse: [ScanHostSnapshot]
    public var changedServices: [ServiceChange]
    public var changedLabels: [LabelChange]
    public var changedAddresses: [AddressChange]
    public var identityConflicts: [IdentityConflict]
    /// Responded in one scan at an address the other scan did not check. No conclusion is drawn.
    public var outsideSharedRange: [ScanHostSnapshot]
    public var uncertainMatches: [String]

    public init(
        scope: ScopeRelation = .identical,
        newlyObserved: [ScanHostSnapshot] = [],
        previouslyObservedNoResponse: [ScanHostSnapshot] = [],
        changedServices: [ServiceChange] = [],
        changedLabels: [LabelChange] = [],
        changedAddresses: [AddressChange] = [],
        identityConflicts: [IdentityConflict] = [],
        outsideSharedRange: [ScanHostSnapshot] = [],
        uncertainMatches: [String] = []
    ) {
        self.scope = scope
        self.newlyObserved = newlyObserved
        self.previouslyObservedNoResponse = previouslyObservedNoResponse
        self.changedServices = changedServices
        self.changedLabels = changedLabels
        self.changedAddresses = changedAddresses
        self.identityConflicts = identityConflicts
        self.outsideSharedRange = outsideSharedRange
        self.uncertainMatches = uncertainMatches
    }

    public var hasDifferences: Bool {
        !(newlyObserved.isEmpty && previouslyObservedNoResponse.isEmpty && changedServices.isEmpty
            && changedLabels.isEmpty && changedAddresses.isEmpty && identityConflicts.isEmpty)
    }
}

public extension ScanHostSnapshot {
    /// Same naming rule as the results table: custom name, then hostname, then nothing.
    var label: String? {
        if let customName, !customName.isEmpty { return customName }
        return HostNaming.cleaned(hostname).map(HostNaming.friendlyDisplayName)
    }
}

public enum ScanHistory {
    /// Compares two completed scans. Absence is only reported for addresses both scans checked.
    public static func compare(older: ScanSnapshot, newer: ScanSnapshot) -> ScanComparison {
        let olderScope = scope(of: older)
        let newerScope = scope(of: newer)
        let relation = relation(olderScope, newerScope)
        var notes = notes(older: older, newer: newer, relation: relation)
        if [(older, olderScope), (newer, newerScope)].contains(where: { $1 != nil && $1?.count != $0.probedCount }) {
            notes.append("A saved range does not match the number of addresses checked, so its scope is uncertain.")
        }

        let before = responders(older)
        let after = responders(newer)
        // An unreadable range counts as covering everything; the note above flags it.
        func bothChecked(_ ip: UInt32) -> Bool {
            (olderScope?.contains(ip) ?? true) && (newerScope?.contains(ip) ?? true)
        }

        var result = ScanComparison(scope: relation)
        var appeared: [ScanHostSnapshot] = []
        var silent: [ScanHostSnapshot] = []

        for (ip, host) in after where before[ip] == nil { appeared.append(host) }
        for (ip, old) in before {
            guard let new = after[ip] else { silent.append(old); continue }
            if let oldMAC = hardwareAddress(old), let newMAC = hardwareAddress(new), oldMAC != newMAC {
                result.identityConflicts.append(IdentityConflict(before: old, after: new))
                continue
            }
            if let oldLabel = old.label, let newLabel = new.label, oldLabel != newLabel {
                result.changedLabels.append(LabelChange(ip: old.ip, before: oldLabel, after: newLabel))
            }
            if Set(old.services.map(\.port)) != Set(new.services.map(\.port)) {
                result.changedServices.append(ServiceChange(ip: old.ip, before: old.services, after: new.services))
            }
        }

        // A hardware address that is unique in both scans can link one device to a new IP.
        let oldByMAC = uniqueByHardwareAddress(before.values)
        let newByMAC = uniqueByHardwareAddress(after.values)
        for old in silent {
            guard let mac = hardwareAddress(old), oldByMAC[mac] != nil, let new = newByMAC[mac],
                  before[new.ip.rawValue] == nil else { continue }
            result.changedAddresses.append(AddressChange(macAddress: mac, before: old, after: new))
        }
        let movedFrom = Set(result.changedAddresses.map(\.before.ip))
        let movedTo = Set(result.changedAddresses.map(\.after.ip))
        silent.removeAll { movedFrom.contains($0.ip) }
        appeared.removeAll { movedTo.contains($0.ip) }

        result.newlyObserved = appeared.filter { bothChecked($0.ip.rawValue) }
        result.previouslyObservedNoResponse = silent.filter { bothChecked($0.ip.rawValue) }
        result.outsideSharedRange = (appeared + silent).filter { !bothChecked($0.ip.rawValue) }

        result.newlyObserved.sort { $0.ip < $1.ip }
        result.previouslyObservedNoResponse.sort { $0.ip < $1.ip }
        result.outsideSharedRange.sort { $0.ip < $1.ip }
        result.changedServices.sort { $0.ip < $1.ip }
        result.changedLabels.sort { $0.ip < $1.ip }
        result.changedAddresses.sort { $0.before.ip < $1.before.ip }
        result.identityConflicts.sort { $0.before.ip < $1.before.ip }
        result.uncertainMatches = notes
        return result
    }

    private static func scope(of snapshot: ScanSnapshot) -> Set<UInt32>? {
        guard let parsed = try? AddressRangeParser.parse(snapshot.targetExpression) else { return nil }
        return Set(parsed.addresses.map(\.rawValue))
    }

    private static func relation(_ older: Set<UInt32>?, _ newer: Set<UInt32>?) -> ScopeRelation {
        guard let older, let newer else { return .unknown }
        if older == newer { return .identical }
        let shared = older.intersection(newer).count
        return shared == 0 ? .disjoint : .overlapping(sharedAddresses: shared)
    }

    private static func notes(older: ScanSnapshot, newer: ScanSnapshot, relation: ScopeRelation) -> [String] {
        var notes: [String] = []
        switch relation {
        case .identical:
            break
        case .overlapping(let shared):
            notes.append("The ranges differ. Only the \(shared) addresses checked by both scans are compared.")
        case .disjoint:
            notes.append("The ranges share no addresses, so these scans cannot show what appeared or stopped responding.")
        case .unknown:
            notes.append("A saved range could not be read, so its scope is uncertain.")
        }
        if older.interfaceNote != newer.interfaceNote {
            notes.append("The scans used different network interfaces. The same IP may be a different device.")
        }
        if older.preferencesSummary != newer.preferencesSummary {
            notes.append("Discovery settings changed between scans, which can change what responds.")
        }
        return notes
    }

    private static func responders(_ snapshot: ScanSnapshot) -> [UInt32: ScanHostSnapshot] {
        Dictionary(
            snapshot.hosts.filter(\.responded).map { ($0.ip.rawValue, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }

    private static func hardwareAddress(_ host: ScanHostSnapshot) -> String? {
        host.macAddress.flatMap { MACAddressParsing.parse($0)?.normalized }
    }

    /// Drops hardware addresses shared by several IPs (routers, proxies), which identify nothing.
    private static func uniqueByHardwareAddress(
        _ hosts: some Sequence<ScanHostSnapshot>
    ) -> [String: ScanHostSnapshot] {
        Dictionary(grouping: hosts.filter { hardwareAddress($0) != nil }) { hardwareAddress($0) ?? "" }
            .compactMapValues { $0.count == 1 ? $0[0] : nil }
    }
}

public protocol ScanHistoryStoring: Sendable {
    func load() throws -> [ScanSnapshot]
    func save(_ items: [ScanSnapshot]) throws
}

public struct FileScanHistoryStore: ScanHistoryStoring {
    public var fileURL: URL
    public var retentionLimit: Int

    public init(fileURL: URL, retentionLimit: Int = 50) {
        self.fileURL = fileURL
        self.retentionLimit = max(1, retentionLimit)
    }

    public static func applicationSupportStore(retentionLimit: Int = 50) throws -> FileScanHistoryStore {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        let dir = base.appendingPathComponent("OpenLANScanner", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return FileScanHistoryStore(
            fileURL: dir.appendingPathComponent("scan-history.json"),
            retentionLimit: retentionLimit
        )
    }

    public static let maxFileByteCount = 8 * 1024 * 1024

    public func load() throws -> [ScanSnapshot] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [] }
        do {
            return try readFile()
        } catch {
            // The next save would replace this file, so keep a copy the user can recover.
            UnreadableFile.keepCopy(of: fileURL)
            throw error
        }
    }

    private func readFile() throws -> [ScanSnapshot] {
        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        if let size = attrs[.size] as? NSNumber, size.intValue > Self.maxFileByteCount {
            throw NSError(
                domain: "ScanHistory",
                code: 1,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "Scan history file exceeds \(Self.maxFileByteCount) bytes."
                ]
            )
        }
        let data = try Data(contentsOf: fileURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode([ScanSnapshot].self, from: data)
    }

    public func save(_ items: [ScanSnapshot]) throws {
        let trimmed = Array(items.sorted { $0.createdAt > $1.createdAt }.prefix(retentionLimit))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(trimmed).write(to: fileURL, options: .atomic)
    }
}

public final class InMemoryScanHistoryStore: ScanHistoryStoring, @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: [ScanSnapshot]())
    public var retentionLimit: Int
    public init(retentionLimit: Int = 50) { self.retentionLimit = retentionLimit }
    public func load() throws -> [ScanSnapshot] { lock.withLock { $0 } }
    public func save(_ items: [ScanSnapshot]) throws {
        let limit = retentionLimit
        lock.withLock { $0 = Array(items.prefix(limit)) }
    }
}
